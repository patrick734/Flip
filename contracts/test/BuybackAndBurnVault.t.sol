// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {SafeCast} from "@openzeppelin/contracts/utils/math/SafeCast.sol";
import {PoolManager} from "@uniswap/v4-core/src/PoolManager.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {PoolIdLibrary} from "@uniswap/v4-core/src/types/PoolId.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {ModifyLiquidityParams, SwapParams} from "@uniswap/v4-core/src/types/PoolOperation.sol";
import {StateLibrary} from "@uniswap/v4-core/src/libraries/StateLibrary.sol";
import {Hooks} from "@uniswap/v4-core/src/libraries/Hooks.sol";
import {TickMath} from "@uniswap/v4-core/src/libraries/TickMath.sol";
import {PoolModifyLiquidityTest} from "@uniswap/v4-core/src/test/PoolModifyLiquidityTest.sol";
import {PoolSwapTest} from "@uniswap/v4-core/src/test/PoolSwapTest.sol";
import {FeeTakingHook} from "@uniswap/v4-core/src/test/FeeTakingHook.sol";
import {BuybackAndBurnVault} from "../src/BuybackAndBurnVault.sol";

contract MockToken is ERC20 {
    constructor(string memory n, string memory s) ERC20(n, s) {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}

/// A stand-in for a fee splitter that makes recipients claim.
contract MockSplitter {
    MockToken public immutable stock;
    bool public broken;

    constructor(MockToken s) {
        stock = s;
    }

    function setBroken(bool b) external {
        broken = b;
    }

    function claim() external {
        require(!broken, "splitter down");
        stock.mint(msg.sender, 5 ether);
    }
}

contract BuybackAndBurnVaultTest is Test {
    using StateLibrary for IPoolManager;
    using PoolIdLibrary for PoolKey;

    address constant DEAD = 0x000000000000000000000000000000000000dEaD;
    uint160 constant SQRT_PRICE_1_1 = 79228162514264337593543950336;
    int24 constant SPACING = 200;
    uint24 constant FEE = 20_000; // the 2% pool tier

    PoolManager manager;
    PoolModifyLiquidityTest lp;
    PoolSwapTest swapper;
    MockToken coin; // the project's Montra token
    MockToken stock; // the tokenized stock quote asset
    PoolKey key;
    BuybackAndBurnVault vault;
    address owner = makeAddr("owner");
    address keeper = makeAddr("keeper");

    function setUp() public {
        manager = new PoolManager(address(this));
        lp = new PoolModifyLiquidityTest(manager);
        swapper = new PoolSwapTest(manager);
        coin = new MockToken("Stockdrip", "SDRIP");
        stock = new MockToken("Tokenized NVDA", "NVDA");
    }

    // ------------------------------------------------------------------ helpers

    function _settings(uint256 threshold) internal pure returns (BuybackAndBurnVault.Settings memory) {
        return BuybackAndBurnVault.Settings({
            threshold: threshold, maxBatch: 0, cooldown: 0, bountyBps: 0, bountyCap: 0, maxImpactBps: 500
        });
    }

    /// A pool between the coin and `quoteAddr` (address(0) = native HYPE), with full-range liquidity.
    function _pool(address quoteAddr, IHooks hooks, uint256 liquidity) internal returns (PoolKey memory k) {
        (address a, address b) = address(coin) < quoteAddr ? (address(coin), quoteAddr) : (quoteAddr, address(coin));
        k = PoolKey({
            currency0: Currency.wrap(a), currency1: Currency.wrap(b), fee: FEE, tickSpacing: SPACING, hooks: hooks
        });
        manager.initialize(k, SQRT_PRICE_1_1);
        coin.mint(address(this), 1e30);
        coin.approve(address(lp), type(uint256).max);
        coin.approve(address(swapper), type(uint256).max);
        uint256 value;
        if (quoteAddr == address(0)) {
            value = liquidity * 2;
            vm.deal(address(this), value * 4);
        } else {
            stock.mint(address(this), 1e30);
            stock.approve(address(lp), type(uint256).max);
            stock.approve(address(swapper), type(uint256).max);
        }
        lp.modifyLiquidity{value: value}(
            k,
            ModifyLiquidityParams({
                tickLower: -887_200, tickUpper: 887_200, liquidityDelta: SafeCast.toInt256(liquidity), salt: 0
            }),
            ""
        );
    }

    function _vault(PoolKey memory k, BuybackAndBurnVault.Settings memory s) internal returns (BuybackAndBurnVault v) {
        v = new BuybackAndBurnVault(manager, k, address(coin), owner, s);
    }

    function _fund(uint256 amount) internal {
        if (vault.quoteIsNative()) vm.deal(address(vault), address(vault).balance + amount);
        else stock.mint(address(vault), amount);
    }

    function _standard() internal {
        key = _pool(address(stock), IHooks(address(0)), 1e22);
        vault = _vault(key, _settings(1 ether));
    }

    receive() external payable {}

    // ------------------------------------------------------------------ burns

    function test_burn_buysAndBurnsEverything() public {
        _standard();
        _fund(10 ether);
        uint256 supplyBefore = coin.totalSupply();

        vm.prank(keeper);
        uint256 burned = vault.triggerBurn(1);

        assertGt(burned, 0, "bought something");
        assertEq(coin.balanceOf(DEAD), burned, "all of it at 0xdEaD");
        assertEq(coin.balanceOf(address(vault)), 0, "nothing left in the vault");
        assertEq(stock.balanceOf(address(vault)), 0, "the whole batch was spent");
        assertEq(vault.totalQuoteSpent(), 10 ether);
        assertEq(vault.totalTokensBurned(), burned);
        assertEq(vault.burnCount(), 1);
        assertEq(vault.lastBurnAt(), block.timestamp);
        assertEq(coin.totalSupply(), supplyBefore, "burn address, not a supply change");
        // ~10 tokens at a 1:1 price, less the 2% pool fee and a little price impact.
        assertApproxEqRel(burned, 9.79 ether, 0.01e18);
    }

    function test_burn_emitsEvent() public {
        _standard();
        _fund(2 ether);
        vm.expectEmit(true, true, false, false, address(vault));
        emit BuybackAndBurnVault.Burn(1, keeper, 0, 0, 0, 0);
        vm.prank(keeper);
        vault.triggerBurn(0);
    }

    function test_burn_whenTokenIsCurrency0() public {
        // Make the quote sort after the coin, so the vault swaps currency1 -> currency0.
        MockToken high;
        do {
            high = new MockToken("Tokenized TSLA", "TSLA");
        } while (address(high) < address(coin));
        stock = high;
        key = _pool(address(stock), IHooks(address(0)), 1e22);
        vault = _vault(key, _settings(1 ether));
        assertFalse(vault.quoteIsCurrency0());
        _fund(5 ether);
        uint256 burned = vault.triggerBurn(1);
        assertEq(coin.balanceOf(DEAD), burned);
        assertGt(burned, 4.8 ether);
    }

    function test_burn_nativeHypeQuote() public {
        key = _pool(address(0), IHooks(address(0)), 1e22);
        vault = _vault(key, _settings(1 ether));
        assertTrue(vault.quoteIsNative());
        assertTrue(vault.quoteIsCurrency0());
        _fund(3 ether);
        uint256 burned = vault.triggerBurn(1);
        assertEq(address(vault).balance, 0);
        assertEq(coin.balanceOf(DEAD), burned);
        assertGt(burned, 2.9 ether);
    }

    function test_burn_throughFeeTakingHook() public {
        // Montra's pools run a hook; this one takes 1.23% of every swap's output.
        address hookAddr = address(
            uint160(
                Hooks.AFTER_SWAP_FLAG | Hooks.AFTER_SWAP_RETURNS_DELTA_FLAG | Hooks.AFTER_ADD_LIQUIDITY_FLAG
                    | Hooks.AFTER_ADD_LIQUIDITY_RETURNS_DELTA_FLAG | Hooks.AFTER_REMOVE_LIQUIDITY_FLAG
                    | Hooks.AFTER_REMOVE_LIQUIDITY_RETURNS_DELTA_FLAG
            )
        );
        vm.etch(hookAddr, address(new FeeTakingHook(manager)).code);
        // This test hook takes its liquidity fee mid-call, before the pool is paid, so the manager needs float.
        coin.mint(address(manager), 1e24);
        stock.mint(address(manager), 1e24);
        key = _pool(address(stock), IHooks(hookAddr), 1e22);
        vault = _vault(key, _settings(1 ether));
        _fund(10 ether);

        uint256 burned = vault.triggerBurn(1);
        assertEq(coin.balanceOf(DEAD), burned);
        assertEq(coin.balanceOf(address(vault)), 0);
        assertEq(vault.totalQuoteSpent(), 10 ether);
        // About 1.23% less than the hookless pool would give.
        assertApproxEqRel(burned, 9.67 ether, 0.01e18);
    }

    function test_revert_belowThreshold() public {
        _standard();
        _fund(0.5 ether);
        vm.expectRevert(abi.encodeWithSelector(BuybackAndBurnVault.BelowThreshold.selector, 0.5 ether, 1 ether));
        vault.triggerBurn(0);
    }

    function test_revert_emptyVaultEvenWithZeroThreshold() public {
        key = _pool(address(stock), IHooks(address(0)), 1e22);
        vault = _vault(key, _settings(0));
        vm.expectRevert(abi.encodeWithSelector(BuybackAndBurnVault.BelowThreshold.selector, 0, 0));
        vault.triggerBurn(0);
    }

    function test_cooldown() public {
        _standard();
        BuybackAndBurnVault.Settings memory s = _settings(1 ether);
        s.cooldown = 1 hours;
        vm.prank(owner);
        vault.setSettings(s);

        _fund(2 ether);
        vault.triggerBurn(0);
        _fund(2 ether);
        vm.expectRevert(abi.encodeWithSelector(BuybackAndBurnVault.CoolingDown.selector, block.timestamp + 1 hours));
        vault.triggerBurn(0);

        vm.warp(block.timestamp + 1 hours);
        vault.triggerBurn(0);
        assertEq(vault.burnCount(), 2);
    }

    function test_bounty_paidToCaller() public {
        _standard();
        BuybackAndBurnVault.Settings memory s = _settings(1 ether);
        s.bountyBps = 100; // 1%
        vm.prank(owner);
        vault.setSettings(s);
        _fund(10 ether);

        (,,,, uint256 batch, uint256 maxBounty) = vault.status();
        assertEq(batch, 10 ether);
        assertEq(maxBounty, 0.1 ether);

        vm.prank(keeper);
        vault.triggerBurn(1);
        // 9.9 spent; the bounty is 1% of what was spent.
        assertEq(vault.totalQuoteSpent(), 9.9 ether);
        assertEq(stock.balanceOf(keeper), 0.099 ether);
        assertEq(vault.totalBounties(), 0.099 ether);
        // The unspent rounding stays for the next burn.
        assertEq(stock.balanceOf(address(vault)), 0.001 ether);
    }

    function test_bounty_capped() public {
        _standard();
        BuybackAndBurnVault.Settings memory s = _settings(1 ether);
        s.bountyBps = 100;
        s.bountyCap = 0.02 ether;
        vm.prank(owner);
        vault.setSettings(s);
        _fund(10 ether);
        vm.prank(keeper);
        vault.triggerBurn(1);
        assertEq(stock.balanceOf(keeper), 0.02 ether);
        assertEq(vault.totalQuoteSpent(), 9.98 ether);
    }

    function test_bounty_inNativeHype() public {
        key = _pool(address(0), IHooks(address(0)), 1e22);
        BuybackAndBurnVault.Settings memory s = _settings(1 ether);
        s.bountyBps = 50;
        vault = _vault(key, s);
        _fund(4 ether);
        vm.prank(keeper);
        vault.triggerBurn(1);
        assertEq(keeper.balance, 0.0199 ether);
    }

    function test_revert_slippage() public {
        _standard();
        _fund(10 ether);
        vm.expectRevert(); // Slippage(bought, min) with the exact bought amount
        vault.triggerBurn(100 ether);
        // Nothing changed.
        assertEq(stock.balanceOf(address(vault)), 10 ether);
        assertEq(vault.burnCount(), 0);
    }

    function test_maxBatch_spendsOnlyTheBatch() public {
        _standard();
        BuybackAndBurnVault.Settings memory s = _settings(1 ether);
        s.maxBatch = 4 ether;
        vm.prank(owner);
        vault.setSettings(s);
        _fund(10 ether);
        vault.triggerBurn(1);
        assertEq(vault.totalQuoteSpent(), 4 ether);
        assertEq(stock.balanceOf(address(vault)), 6 ether);
    }

    function test_impactLimit_stopsTheSwapAndKeepsTheRest() public {
        // Thin pool: 50 of each side. A 40-unit batch would move the price far more than 5%.
        key = _pool(address(stock), IHooks(address(0)), 50 ether);
        vault = _vault(key, _settings(1 ether));
        (uint160 before,,,) = IPoolManager(address(manager)).getSlot0(key.toId());
        _fund(40 ether);

        vault.triggerBurn(1);
        (uint160 afterPrice,,,) = IPoolManager(address(manager)).getSlot0(key.toId());

        uint256 spent = vault.totalQuoteSpent();
        assertLt(spent, 40 ether, "stopped early");
        assertEq(stock.balanceOf(address(vault)), 40 ether - spent, "the rest waits for the next burn");
        // The price (sqrtPrice squared) moved by at most 5%.
        uint256 ratio = uint256(afterPrice) * 1e18 / before;
        uint256 priceRatio = ratio * ratio / 1e18;
        bool zeroForOne = vault.quoteIsCurrency0();
        if (zeroForOne) assertGe(priceRatio, 0.95e18 - 1e12);
        else assertLe(priceRatio, 1.05e18 + 1e12);
    }

    function test_impactLimit_frontRunCostsTheAttacker() public {
        // Someone pumps the price right before the burn: the vault buys fewer tokens but never more than 5% past
        // the price it finds, and a minTokensOut quoted before the pump makes the burn revert instead.
        _standard();
        _fund(10 ether);
        uint256 quoted = 9.7 ether; // what the site quoted before the pump (a little under the 9.79 expected)

        bool zeroForOne = vault.quoteIsCurrency0();
        swapper.swap(
            key,
            SwapParams({
                zeroForOne: zeroForOne,
                amountSpecified: -int256(2_000 ether),
                sqrtPriceLimitX96: zeroForOne ? TickMath.MIN_SQRT_PRICE + 1 : TickMath.MAX_SQRT_PRICE - 1
            }),
            PoolSwapTest.TestSettings({takeClaims: false, settleUsingBurn: false}),
            ""
        );
        vm.expectRevert();
        vault.triggerBurn(quoted);
    }

    function test_burnHeld() public {
        _standard();
        coin.mint(address(vault), 7 ether);
        vault.burnHeld();
        assertEq(coin.balanceOf(DEAD), 7 ether);
        assertEq(vault.totalTokensBurned(), 7 ether);
    }

    function test_unlockCallback_onlyPoolManager() public {
        _standard();
        vm.expectRevert(BuybackAndBurnVault.NotPoolManager.selector);
        vault.unlockCallback(abi.encode(uint256(1)));
    }

    // ------------------------------------------------------------------ fee source

    function test_feeSource_pullsBeforeBurn() public {
        _standard();
        MockSplitter splitter = new MockSplitter(stock);
        vm.prank(owner);
        vault.setFeeSource(address(splitter), abi.encodeCall(MockSplitter.claim, ()));
        // The vault holds nothing; the burn pulls 5 from the splitter first.
        vault.triggerBurn(1);
        assertEq(vault.totalQuoteSpent(), 5 ether);
    }

    function test_feeSource_failureDoesNotBlockBurns() public {
        _standard();
        MockSplitter splitter = new MockSplitter(stock);
        splitter.setBroken(true);
        vm.prank(owner);
        vault.setFeeSource(address(splitter), abi.encodeCall(MockSplitter.claim, ()));
        _fund(2 ether);
        vm.expectEmit(true, false, false, false, address(vault));
        emit BuybackAndBurnVault.FeeClaimFailed(address(splitter));
        vault.triggerBurn(1);
        assertEq(vault.totalQuoteSpent(), 2 ether);
    }

    function test_feeSource_cannotBeTheQuoteTokenOrPoolManager() public {
        _standard();
        vm.startPrank(owner);
        vm.expectRevert(BuybackAndBurnVault.ProtectedAsset.selector);
        vault.setFeeSource(address(stock), abi.encodeCall(ERC20.transfer, (owner, 1 ether)));
        vm.expectRevert(BuybackAndBurnVault.ProtectedAsset.selector);
        vault.setFeeSource(address(coin), "");
        vm.expectRevert(BuybackAndBurnVault.ProtectedAsset.selector);
        vault.setFeeSource(address(manager), "");
        vm.stopPrank();
    }

    // ------------------------------------------------------------------ owner

    function test_settings_onlyOwner() public {
        _standard();
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, address(this)));
        vault.setSettings(_settings(0));
    }

    function test_settings_hardLimits() public {
        _standard();
        BuybackAndBurnVault.Settings memory s = _settings(1 ether);
        vm.startPrank(owner);
        s.bountyBps = 101;
        vm.expectRevert(BuybackAndBurnVault.InvalidSetting.selector);
        vault.setSettings(s);
        s.bountyBps = 0;
        s.maxImpactBps = 0;
        vm.expectRevert(BuybackAndBurnVault.InvalidSetting.selector);
        vault.setSettings(s);
        s.maxImpactBps = 1_501;
        vm.expectRevert(BuybackAndBurnVault.InvalidSetting.selector);
        vault.setSettings(s);
        s.maxImpactBps = 500;
        s.cooldown = 8 days;
        vm.expectRevert(BuybackAndBurnVault.InvalidSetting.selector);
        vault.setSettings(s);
        s.cooldown = 0;
        s.maxBatch = 0.5 ether; // below the threshold
        vm.expectRevert(BuybackAndBurnVault.InvalidSetting.selector);
        vault.setSettings(s);
        vm.stopPrank();
    }

    function test_rescue_neverTheQuoteOrTheCoin() public {
        _standard();
        _fund(5 ether);
        coin.mint(address(vault), 1 ether);
        vm.startPrank(owner);
        vm.expectRevert(BuybackAndBurnVault.ProtectedAsset.selector);
        vault.rescue(address(stock), owner, 5 ether);
        vm.expectRevert(BuybackAndBurnVault.ProtectedAsset.selector);
        vault.rescue(address(coin), owner, 1 ether);
        // Something unrelated can be returned.
        MockToken stray = new MockToken("Stray", "STRAY");
        stray.mint(address(vault), 3 ether);
        vault.rescue(address(stray), owner, 3 ether);
        assertEq(stray.balanceOf(owner), 3 ether);
        vm.stopPrank();
    }

    function test_rescue_nativeOnlyWhenHypeIsNotTheQuote() public {
        _standard();
        vm.deal(address(vault), 1 ether);
        vm.prank(owner);
        vault.rescue(address(0), owner, 1 ether);
        assertEq(owner.balance, 1 ether);

        key = _pool(address(0), IHooks(address(0)), 1e22);
        BuybackAndBurnVault native = _vault(key, _settings(1 ether));
        vm.deal(address(native), 1 ether);
        vm.prank(owner);
        vm.expectRevert(BuybackAndBurnVault.ProtectedAsset.selector);
        native.rescue(address(0), owner, 1 ether);
    }

    function test_ownership_twoStep() public {
        _standard();
        address next = makeAddr("next");
        vm.prank(owner);
        vault.transferOwnership(next);
        assertEq(vault.owner(), owner);
        vm.prank(next);
        vault.acceptOwnership();
        assertEq(vault.owner(), next);
    }

    function test_constructor_rejectsAKeyWithoutTheCoin() public {
        key = _pool(address(stock), IHooks(address(0)), 1e22);
        MockToken other = new MockToken("Other", "OTH");
        vm.expectRevert(BuybackAndBurnVault.InvalidPoolKey.selector);
        new BuybackAndBurnVault(manager, key, address(other), owner, _settings(1 ether));
    }

    function test_constructor_rejectsUnsortedKey() public {
        key = _pool(address(stock), IHooks(address(0)), 1e22);
        PoolKey memory flipped = PoolKey({
            currency0: key.currency1, currency1: key.currency0, fee: FEE, tickSpacing: SPACING, hooks: key.hooks
        });
        vm.expectRevert(BuybackAndBurnVault.InvalidPoolKey.selector);
        new BuybackAndBurnVault(manager, flipped, address(coin), owner, _settings(1 ether));
    }

    // ------------------------------------------------------------------ fuzz

    function testFuzz_burnNeverSpendsMoreThanTheBatch(uint96 amount, uint16 bountyBps) public {
        uint256 a = bound(uint256(amount), 1 ether, 200 ether);
        uint16 b = uint16(bound(bountyBps, 0, 100));
        key = _pool(address(stock), IHooks(address(0)), 1e22);
        BuybackAndBurnVault.Settings memory s = _settings(1 ether);
        s.bountyBps = b;
        vault = _vault(key, s);
        _fund(a);

        vm.prank(keeper);
        uint256 burned = vault.triggerBurn(1);
        assertGt(burned, 0);
        assertEq(coin.balanceOf(DEAD), burned);
        assertLe(vault.totalQuoteSpent() + stock.balanceOf(keeper), a);
        assertEq(
            vault.totalQuoteSpent() + stock.balanceOf(keeper) + stock.balanceOf(address(vault)),
            a,
            "every unit accounted for"
        );
    }
}
