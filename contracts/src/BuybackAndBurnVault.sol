// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable, Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "@uniswap/v4-core/src/interfaces/callback/IUnlockCallback.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolId, PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {BalanceDelta} from "@uniswap/v4-core/src/types/BalanceDelta.sol";
import {SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";

/**
 * @title BuybackAndBurnVault
 * @notice One recipient slot of a Montra Fee Splitter. It collects trading fees in the pool's quote asset (a
 *         tokenized stock ERC-20, or native HYPE), and anyone can trigger a burn once the balance reaches the
 *         threshold: the vault swaps the batch for the project token in the project's own Uniswap v4 pool and sends
 *         100% of what it bought to 0x…dEaD. The caller may earn a small, capped bounty in the quote asset.
 *
 *         Swaps go straight through the v4 PoolManager (unlock → swap → settle → take), so no router is trusted and
 *         the bought tokens never sit in the vault. Three guards limit what a manipulated price can cost a batch:
 *          - `minTokensOut` from the caller (the site quotes it right before sending),
 *          - `maxImpactBps`: the swap stops at that price move from the pre-swap price (the rest waits for the next
 *            burn), and a pool hook can never make the vault pay more than the batch,
 *          - `maxBatch` and `cooldown`, which cap how much is exposed per burn and how often.
 *
 *         The owner can tune those settings within hard limits, point the vault at a fee source to pull from, and
 *         rescue unrelated tokens. The owner can never withdraw the quote asset or the project token.
 */
contract BuybackAndBurnVault is IUnlockCallback, Ownable2Step, ReentrancyGuard {
    using SafeERC20 for IERC20;
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;

    address public constant DEAD = 0x000000000000000000000000000000000000dEaD;
    uint256 public constant BPS = 10_000;
    /// @notice The caller bounty can never exceed 1% of a batch.
    uint16 public constant MAX_BOUNTY_BPS = 100;
    /// @notice The per-swap price-impact limit can never be set above 15%.
    uint16 public constant MAX_IMPACT_BPS = 1_500;
    /// @notice Cooldowns longer than a week aren't allowed (they'd effectively stop burns).
    uint32 public constant MAX_COOLDOWN = 7 days;

    IPoolManager public immutable poolManager;
    /// @notice The project's Montra token, bought and burned.
    address public immutable token;
    /// @notice The quote asset fees arrive in: a tokenized stock ERC-20, or address(0) for native HYPE.
    address public immutable quote;
    /// @notice True when the quote asset is the pool's currency0 (so buying the token swaps 0 → 1).
    bool public immutable quoteIsCurrency0;
    PoolId public immutable poolId;

    // The pool key, kept as immutables (a PoolKey struct can't be immutable).
    Currency private immutable _currency0;
    Currency private immutable _currency1;
    uint24 private immutable _fee;
    int24 private immutable _tickSpacing;
    IHooks private immutable _hooks;

    /// @notice Minimum quote balance before a burn can run.
    uint256 public threshold;
    /// @notice Most quote asset spent per burn (0 = the whole balance).
    uint256 public maxBatch;
    /// @notice Seconds between burns.
    uint32 public cooldown;
    /// @notice Caller bounty, in basis points of the amount actually spent.
    uint16 public bountyBps;
    /// @notice Bounty cap per burn in quote units (0 = no cap beyond the 1% limit).
    uint256 public bountyCap;
    /// @notice Furthest the pool price may move during one buyback swap, in basis points.
    uint16 public maxImpactBps;

    /// @notice Optional contract to pull fees from before each burn (e.g. a splitter's claim function).
    address public feeSource;
    bytes public feeClaimData;

    uint256 public totalQuoteSpent;
    uint256 public totalTokensBurned;
    uint256 public totalBounties;
    uint64 public burnCount;
    uint64 public lastBurnAt;

    event Burn(
        uint256 indexed id,
        address indexed caller,
        uint256 quoteSpent,
        uint256 tokensBurned,
        uint256 bounty,
        uint256 timestamp
    );
    event HeldTokensBurned(address indexed caller, uint256 amount);
    event SettingsUpdated(
        uint256 threshold, uint256 maxBatch, uint32 cooldown, uint16 bountyBps, uint256 bountyCap, uint16 maxImpactBps
    );
    event FeeSourceSet(address indexed source, bytes data);
    event FeeClaimFailed(address indexed source);
    event Rescued(address indexed asset, address indexed to, uint256 amount);

    error InvalidPoolKey();
    error InvalidSetting();
    error BelowThreshold(uint256 balance, uint256 threshold);
    error CoolingDown(uint256 readyAt);
    error Slippage(uint256 tokensOut, uint256 minTokensOut);
    error NothingBought();
    error NotPoolManager();
    error Overpaid(uint256 paid, uint256 budget);
    error ProtectedAsset();
    error BalanceDropped();
    error TransferFailed();

    struct Settings {
        uint256 threshold;
        uint256 maxBatch;
        uint32 cooldown;
        uint16 bountyBps;
        uint256 bountyCap;
        uint16 maxImpactBps;
    }

    constructor(IPoolManager poolManager_, PoolKey memory key, address token_, address owner_, Settings memory s)
        Ownable(owner_)
    {
        address c0 = Currency.unwrap(key.currency0);
        address c1 = Currency.unwrap(key.currency1);
        if (address(poolManager_) == address(0) || c0 >= c1 || (token_ != c0 && token_ != c1) || token_ == address(0)) {
            revert InvalidPoolKey();
        }
        poolManager = poolManager_;
        token = token_;
        quoteIsCurrency0 = token_ == c1;
        quote = quoteIsCurrency0 ? c0 : c1;
        _currency0 = key.currency0;
        _currency1 = key.currency1;
        _fee = key.fee;
        _tickSpacing = key.tickSpacing;
        _hooks = key.hooks;
        poolId = key.toId();
        _setSettings(s);
    }

    /// @notice Native HYPE is accepted (fee splitters may push it); it's only spent when HYPE is the quote asset.
    receive() external payable {}

    // ------------------------------------------------------------------ views

    function poolKey() public view returns (PoolKey memory) {
        return
            PoolKey({currency0: _currency0, currency1: _currency1, fee: _fee, tickSpacing: _tickSpacing, hooks: _hooks});
    }

    function quoteIsNative() public view returns (bool) {
        return quote == address(0);
    }

    /// @notice Quote asset waiting to be burned.
    function quoteBalance() public view returns (uint256) {
        return quoteIsNative() ? address(this).balance : IERC20(quote).balanceOf(address(this));
    }

    /// @notice When the next burn may run (0 before the first one).
    function readyAt() public view returns (uint256) {
        return lastBurnAt == 0 ? 0 : uint256(lastBurnAt) + cooldown;
    }

    /**
     * @notice Everything the site needs in one call: balance, threshold, whether a burn can run now, the batch it
     *         would spend and the most the caller could earn for it.
     */
    function status()
        external
        view
        returns (uint256 balance, uint256 threshold_, uint256 readyAt_, bool canBurn, uint256 batch, uint256 maxBounty)
    {
        balance = quoteBalance();
        threshold_ = threshold;
        readyAt_ = readyAt();
        canBurn = balance >= threshold && balance > 0 && block.timestamp >= readyAt_;
        batch = maxBatch == 0 ? balance : Math.min(balance, maxBatch);
        maxBounty = _bountyFor(batch);
    }

    // ------------------------------------------------------------------ burns

    /**
     * @notice Buy the project token with the accumulated quote asset and burn all of it. Anyone can call this once
     *         the balance reaches the threshold and the cooldown has passed.
     * @param minTokensOut Fewest tokens the batch must buy, or the whole call reverts.
     * @return tokensBurned Tokens sent to 0x…dEaD by this call.
     */
    function triggerBurn(uint256 minTokensOut) external nonReentrant returns (uint256 tokensBurned) {
        _claimFees();
        uint256 balance = quoteBalance();
        if (balance == 0 || balance < threshold) revert BelowThreshold(balance, threshold);
        uint256 ready = readyAt();
        if (block.timestamp < ready) revert CoolingDown(ready);

        uint256 batch = maxBatch == 0 ? balance : Math.min(balance, maxBatch);
        // Keep the largest possible bounty aside; the real bounty is a share of what the swap actually spent.
        uint256 budget = batch - _bountyFor(batch);

        (uint256 spent, uint256 bought) = abi.decode(poolManager.unlock(abi.encode(budget)), (uint256, uint256));
        if (bought == 0) revert NothingBought();
        if (bought < minTokensOut) revert Slippage(bought, minTokensOut);

        uint256 bounty = _bountyFor(spent);
        uint64 id = ++burnCount;
        lastBurnAt = uint64(block.timestamp);
        totalQuoteSpent += spent;
        totalTokensBurned += bought;
        totalBounties += bounty;
        if (bounty != 0) _payQuote(msg.sender, bounty);

        emit Burn(id, msg.sender, spent, bought, bounty, block.timestamp);
        return bought;
    }

    /// @notice Burns any project tokens sent to the vault directly (they're never meant to stay here).
    function burnHeld() external nonReentrant returns (uint256 amount) {
        amount = IERC20(token).balanceOf(address(this));
        if (amount == 0) return 0;
        IERC20(token).safeTransfer(DEAD, amount);
        totalTokensBurned += amount;
        emit HeldTokensBurned(msg.sender, amount);
    }

    /// @notice Pull fees from the configured fee source now (also done automatically before each burn).
    function claimFees() external nonReentrant {
        _claimFees();
    }

    /// @inheritdoc IUnlockCallback
    function unlockCallback(bytes calldata data) external returns (bytes memory) {
        if (msg.sender != address(poolManager)) revert NotPoolManager();
        uint256 budget = abi.decode(data, (uint256));

        PoolKey memory key = poolKey();
        bool zeroForOne = quoteIsCurrency0;
        BalanceDelta delta = poolManager.swap(
            key,
            SwapParams({
                zeroForOne: zeroForOne,
                amountSpecified: -SafeCast.toInt256(budget),
                sqrtPriceLimitX96: _priceLimit(zeroForOne)
            }),
            ""
        );
        (int128 inDelta, int128 outDelta) =
            zeroForOne ? (delta.amount0(), delta.amount1()) : (delta.amount1(), delta.amount0());
        // Signs are checked before each cast: a negative delta is owed by the vault, a positive one is owed to it.
        // forge-lint: disable-next-line(unsafe-typecast)
        uint256 paid = inDelta < 0 ? uint256(uint128(-inDelta)) : 0;
        // forge-lint: disable-next-line(unsafe-typecast)
        uint256 bought = outDelta > 0 ? uint256(uint128(outDelta)) : 0;
        // A hook could in principle charge more than the exact input; the vault never pays beyond the batch.
        if (paid > budget) revert Overpaid(paid, budget);

        Currency quoteCurrency = zeroForOne ? key.currency0 : key.currency1;
        Currency tokenCurrency = zeroForOne ? key.currency1 : key.currency0;
        if (paid != 0) {
            if (quoteIsNative()) {
                poolManager.settle{value: paid}();
            } else {
                poolManager.sync(quoteCurrency);
                IERC20(quote).safeTransfer(address(poolManager), paid);
                poolManager.settle();
            }
        }
        // The bought tokens go from the pool straight to the burn address.
        if (bought != 0) poolManager.take(tokenCurrency, DEAD, bought);
        return abi.encode(paid, bought);
    }

    // ------------------------------------------------------------------ owner

    function setSettings(Settings calldata s) external onlyOwner {
        _setSettings(s);
    }

    /**
     * @notice Point the vault at a contract to pull fees from before each burn (for fee splitters that make recipients
     *         claim). The call can't target the quote asset, the project token or the PoolManager, it sends no HYPE,
     *         and it must never lower the vault's quote balance, so it can't be used to move the vault's funds.
     *         Set `source` to address(0) to turn it off.
     */
    function setFeeSource(address source, bytes calldata data) external onlyOwner {
        if (
            source != address(0)
                && (source == quote || source == token || source == address(poolManager) || source == address(this))
        ) {
            revert ProtectedAsset();
        }
        feeSource = source;
        feeClaimData = data;
        emit FeeSourceSet(source, data);
    }

    /// @notice Recover tokens sent here by mistake. Never the quote asset or the project token.
    function rescue(address asset, address to, uint256 amount) external onlyOwner {
        if (asset == quote || asset == token) revert ProtectedAsset();
        if (asset == address(0)) {
            (bool ok,) = to.call{value: amount}("");
            if (!ok) revert TransferFailed();
        } else {
            IERC20(asset).safeTransfer(to, amount);
        }
        emit Rescued(asset, to, amount);
    }

    // ------------------------------------------------------------------ internals

    function _setSettings(Settings memory s) internal {
        if (
            s.bountyBps > MAX_BOUNTY_BPS || s.maxImpactBps == 0 || s.maxImpactBps > MAX_IMPACT_BPS
                || s.cooldown > MAX_COOLDOWN
        ) {
            revert InvalidSetting();
        }
        if (s.maxBatch != 0 && s.maxBatch < s.threshold) revert InvalidSetting();
        threshold = s.threshold;
        maxBatch = s.maxBatch;
        cooldown = s.cooldown;
        bountyBps = s.bountyBps;
        bountyCap = s.bountyCap;
        maxImpactBps = s.maxImpactBps;
        emit SettingsUpdated(s.threshold, s.maxBatch, s.cooldown, s.bountyBps, s.bountyCap, s.maxImpactBps);
    }

    function _bountyFor(uint256 amount) internal view returns (uint256 b) {
        b = amount * bountyBps / BPS;
        if (bountyCap != 0 && b > bountyCap) b = bountyCap;
    }

    function _claimFees() internal {
        address source = feeSource;
        if (source == address(0)) return;
        uint256 before = quoteBalance();
        (bool ok,) = source.call(feeClaimData);
        if (!ok) emit FeeClaimFailed(source);
        if (quoteBalance() < before) revert BalanceDropped();
    }

    /// @dev The price this swap may not move past: maxImpactBps away from the current price, in the swap's direction.
    function _priceLimit(bool zeroForOne) internal view returns (uint160) {
        (uint160 sqrtPrice,,,) = poolManager.getSlot0(poolId);
        // sqrt(1 ± impact), scaled by 1e18: the price itself moves by exactly maxImpactBps.
        uint256 factor = Math.sqrt((zeroForOne ? BPS - maxImpactBps : BPS + maxImpactBps) * 1e36 / BPS);
        uint256 limit = uint256(sqrtPrice) * factor / 1e18;
        if (zeroForOne) {
            uint256 floor = uint256(TickMath.MIN_SQRT_PRICE) + 1;
            return uint160(limit < floor ? floor : limit);
        }
        uint256 ceil = uint256(TickMath.MAX_SQRT_PRICE) - 1;
        return uint160(limit > ceil ? ceil : limit);
    }

    function _payQuote(address to, uint256 amount) internal {
        if (quoteIsNative()) {
            (bool ok,) = to.call{value: amount}("");
            if (!ok) revert TransferFailed();
        } else {
            IERC20(quote).safeTransfer(to, amount);
        }
    }
}
