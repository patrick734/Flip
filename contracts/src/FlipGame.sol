// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Ownable, Ownable2Step} from "@openzeppelin/contracts/access/Ownable2Step.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/**
 * @title FlipGame
 * @notice Head-to-head coin flips in HYPE, settled by commit-reveal so neither player can steer the result.
 *
 *         1. The maker stakes HYPE and posts `commit = keccak256(abi.encode(address(this), maker, secret))`.
 *         2. A taker matches the stake, calls heads or tails, and adds a random `seed` of their own.
 *         3. The maker reveals `secret`. The coin is the lowest bit of `keccak256(abi.encode(secret, seed))`
 *            (0 = heads, 1 = tails); the taker wins if it lands on their call.
 *
 *         The maker fixed the secret before seeing the seed, and the taker chose the seed without knowing the secret,
 *         so neither can aim the result. A maker who doesn't reveal within the game's reveal window forfeits: the
 *         taker can then claim the whole pot. Withholding a losing reveal therefore never helps the maker.
 *
 *         An open game can be cancelled, but a cancel only takes effect `CANCEL_DELAY` later and the game stays
 *         joinable until then, so a maker can't dodge a join by cancelling at the last moment. Each commitment can be
 *         used once, so a secret revealed in one game can't be reused to make another game predictable.
 *
 *         The winner gets the pot minus a cut (`cutBps`, at most `MAX_CUT_BPS`) that goes to the fee vault, where
 *         it buys and burns $FLIP. If a payout can't be delivered to a wallet, it's kept for that wallet to
 *         withdraw. The owner can change the cut within its cap and the minimum stake, nothing else.
 */
contract FlipGame is Ownable2Step, ReentrancyGuard {
    uint16 public constant MAX_CUT_BPS = 500;
    uint256 public constant MAX_MIN_STAKE = 1 ether;
    uint32 public constant CANCEL_DELAY = 2 minutes;
    uint32 public constant MIN_REVEAL_WINDOW = 5 minutes;
    uint32 public constant MAX_REVEAL_WINDOW = 2 days;

    enum State {
        None,
        Open,
        Joined,
        Settled,
        Cancelled
    }

    struct Game {
        address maker;
        State state;
        /// @notice The taker's call: 0 = heads, 1 = tails.
        uint8 side;
        /// @notice How the coin landed (set when settled by a reveal).
        uint8 coin;
        /// @notice Settled because the maker didn't reveal in time.
        bool forfeited;
        uint32 revealWindow;
        /// @notice Which of the maker's games this is (0, 1, 2…), so the site can re-derive the secret.
        uint32 makerIndex;
        uint40 createdAt;
        address taker;
        uint40 joinedAt;
        /// @notice When a requested cancel takes effect (0 = none requested).
        uint40 closesAt;
        address winner;
        uint256 stake;
        bytes32 commit;
        bytes32 seed;
        /// @notice The maker's secret, once revealed (anyone can recompute the coin with `coinFor(secret, seed)`).
        bytes32 secret;
    }

    address payable public immutable feeVault;
    uint16 public cutBps;
    uint256 public minStake;

    Game[] private _games;
    mapping(address => uint256[]) private _made;
    mapping(address => uint256[]) private _joined;
    mapping(bytes32 => bool) public commitUsed;
    /// @notice Payouts that couldn't be delivered, waiting for their owner to withdraw.
    mapping(address => uint256) public owed;

    uint256 public totalWagered;
    uint256 public totalCut;
    uint256 public gamesSettled;

    event GameCreated(
        uint256 indexed id, address indexed maker, uint256 stake, bytes32 commit, uint32 revealWindow, uint32 makerIndex
    );
    event GameJoined(uint256 indexed id, address indexed taker, uint8 side, bytes32 seed);
    event CancelRequested(uint256 indexed id, uint40 closesAt);
    event GameCancelled(uint256 indexed id);
    /// @notice The maker's secret, published so anyone can recompute the coin with `coinFor(secret, seed)`.
    event Revealed(uint256 indexed id, bytes32 secret);
    event GameSettled(
        uint256 indexed id, address indexed winner, uint8 coin, bool forfeited, uint256 payout, uint256 cut
    );
    event PayoutHeld(address indexed to, uint256 amount);
    event OwedWithdrawn(address indexed to, uint256 amount);
    event SettingsSet(uint16 cutBps, uint256 minStake);

    error InvalidConfig();
    error BadGame();
    error CommitUsed();
    error WrongValue(uint256 expected);
    error NotOpen();
    error NotJoined();
    error NotMaker();
    error OwnGame();
    error Closing();
    error NotClosedYet(uint256 at);
    error BadSecret();
    error RevealWindowOpen(uint256 until);
    error NothingOwed();
    error TransferFailed();

    constructor(address owner_, address payable feeVault_, uint16 cutBps_, uint256 minStake_) Ownable(owner_) {
        if (feeVault_ == address(0)) revert InvalidConfig();
        feeVault = feeVault_;
        _set(cutBps_, minStake_);
    }

    // ------------------------------------------------------------------ maker

    /**
     * @notice Opens a game for `msg.value` HYPE. `commit` must be `commitOf(msg.sender, secret)` for a secret only you
     *         know; keep it, you'll need it to reveal. `revealWindow` is how long you have to reveal once someone
     *         joins (5 minutes to 2 days). If you don't reveal in time, the taker wins the pot.
     */
    function create(bytes32 commit, uint32 revealWindow) external payable nonReentrant returns (uint256 id) {
        if (msg.value < minStake || msg.value == 0 || commit == bytes32(0)) revert BadGame();
        if (revealWindow < MIN_REVEAL_WINDOW || revealWindow > MAX_REVEAL_WINDOW) revert BadGame();
        if (commitUsed[commit]) revert CommitUsed();
        commitUsed[commit] = true;
        id = _games.length;
        uint32 index = uint32(_made[msg.sender].length);
        _games.push(
            Game({
                maker: msg.sender,
                state: State.Open,
                side: 0,
                coin: 0,
                forfeited: false,
                revealWindow: revealWindow,
                makerIndex: index,
                createdAt: uint40(block.timestamp),
                taker: address(0),
                joinedAt: 0,
                closesAt: 0,
                winner: address(0),
                stake: msg.value,
                commit: commit,
                seed: bytes32(0),
                secret: bytes32(0)
            })
        );
        _made[msg.sender].push(id);
        emit GameCreated(id, msg.sender, msg.value, commit, revealWindow, index);
    }

    /// @notice Asks to close an open game. It stays joinable for `CANCEL_DELAY`; after that, `reclaim` returns the stake.
    function cancel(uint256 id) external {
        Game storage g = _games[id];
        if (msg.sender != g.maker) revert NotMaker();
        if (g.state != State.Open) revert NotOpen();
        if (g.closesAt != 0) revert Closing();
        g.closesAt = uint40(block.timestamp + CANCEL_DELAY);
        emit CancelRequested(id, g.closesAt);
    }

    /// @notice Returns the stake of a game whose cancel has taken effect (nobody joined).
    function reclaim(uint256 id) external nonReentrant {
        Game storage g = _games[id];
        if (g.state != State.Open || g.closesAt == 0) revert NotOpen();
        if (block.timestamp < g.closesAt) revert NotClosedYet(g.closesAt);
        g.state = State.Cancelled;
        _pay(g.maker, g.stake);
        emit GameCancelled(id);
    }

    /// @notice Settles a joined game by revealing the maker's secret. Anyone holding the secret may call it.
    function reveal(uint256 id, bytes32 secret) external nonReentrant {
        Game storage g = _games[id];
        if (g.state != State.Joined) revert NotJoined();
        if (commitOf(g.maker, secret) != g.commit) revert BadSecret();
        uint8 coin = coinFor(secret, g.seed);
        g.coin = coin;
        g.secret = secret;
        emit Revealed(id, secret);
        _settle(id, g, coin == g.side ? g.taker : g.maker, false);
    }

    // ------------------------------------------------------------------ taker

    /**
     * @notice Joins an open game by matching its stake, calling `side` (0 = heads, 1 = tails) and adding a random
     *         `seed` (any 32 random bytes; the site makes one for you).
     */
    function join(uint256 id, uint8 side, bytes32 seed) external payable nonReentrant {
        Game storage g = _games[id];
        if (g.state != State.Open) revert NotOpen();
        if (g.closesAt != 0 && block.timestamp >= g.closesAt) revert NotOpen();
        if (msg.sender == g.maker) revert OwnGame();
        if (side > 1) revert BadGame();
        if (msg.value != g.stake) revert WrongValue(g.stake);
        g.state = State.Joined;
        g.taker = msg.sender;
        g.side = side;
        g.seed = seed;
        g.joinedAt = uint40(block.timestamp);
        _joined[msg.sender].push(id);
        emit GameJoined(id, msg.sender, side, seed);
    }

    /// @notice If the maker hasn't revealed within the reveal window, the taker takes the pot. Anyone may call it.
    function claimForfeit(uint256 id) external nonReentrant {
        Game storage g = _games[id];
        if (g.state != State.Joined) revert NotJoined();
        uint256 until = revealDeadline(id);
        if (block.timestamp < until) revert RevealWindowOpen(until);
        g.forfeited = true;
        _settle(id, g, g.taker, true);
    }

    /// @notice Withdraws payouts that couldn't be delivered earlier.
    function withdrawOwed() external nonReentrant {
        uint256 amount = owed[msg.sender];
        if (amount == 0) revert NothingOwed();
        owed[msg.sender] = 0;
        (bool ok,) = msg.sender.call{value: amount}("");
        if (!ok) revert TransferFailed();
        emit OwedWithdrawn(msg.sender, amount);
    }

    // ------------------------------------------------------------------ views

    /// @notice The commitment for `secret` in a game made by `maker`.
    function commitOf(address maker, bytes32 secret) public view returns (bytes32) {
        return keccak256(abi.encode(address(this), maker, secret));
    }

    /// @notice How the coin lands for a secret and a seed: 0 = heads, 1 = tails.
    function coinFor(bytes32 secret, bytes32 seed) public pure returns (uint8) {
        return uint8(uint256(keccak256(abi.encode(secret, seed))) & 1);
    }

    /// @notice When a joined game's maker loses the right to reveal.
    function revealDeadline(uint256 id) public view returns (uint256) {
        Game storage g = _games[id];
        return g.joinedAt == 0 ? 0 : uint256(g.joinedAt) + g.revealWindow;
    }

    /// @notice Whether a game can be joined right now.
    function isJoinable(uint256 id) external view returns (bool) {
        Game storage g = _games[id];
        return g.state == State.Open && (g.closesAt == 0 || block.timestamp < g.closesAt);
    }

    function gameCount() external view returns (uint256) {
        return _games.length;
    }

    function getGame(uint256 id) external view returns (Game memory) {
        return _games[id];
    }

    /// @notice Games this wallet opened (in order; a game's `makerIndex` is its position here).
    function gamesMadeBy(address a) external view returns (uint256[] memory) {
        return _made[a];
    }

    function gamesMadeCount(address a) external view returns (uint256) {
        return _made[a].length;
    }

    function gamesJoinedBy(address a) external view returns (uint256[] memory) {
        return _joined[a];
    }

    /// @notice What the winner of a game with this stake receives.
    function payoutFor(uint256 stake) public view returns (uint256) {
        return 2 * stake - (2 * stake * cutBps) / 10_000;
    }

    // ------------------------------------------------------------------ owner

    function setSettings(uint16 cutBps_, uint256 minStake_) external onlyOwner {
        _set(cutBps_, minStake_);
    }

    // --------------------------------------------------------------- internal

    function _set(uint16 cutBps_, uint256 minStake_) private {
        if (cutBps_ > MAX_CUT_BPS || minStake_ > MAX_MIN_STAKE) revert InvalidConfig();
        cutBps = cutBps_;
        minStake = minStake_;
        emit SettingsSet(cutBps_, minStake_);
    }

    function _settle(uint256 id, Game storage g, address winner, bool forfeited) private {
        g.state = State.Settled;
        g.winner = winner;
        uint256 pot = 2 * g.stake;
        uint256 cut = (pot * cutBps) / 10_000;
        uint256 payout = pot - cut;
        totalWagered += pot;
        totalCut += cut;
        ++gamesSettled;
        emit GameSettled(id, winner, g.coin, forfeited, payout, cut);
        if (cut != 0) {
            (bool ok,) = feeVault.call{value: cut}("");
            if (!ok) revert TransferFailed();
        }
        _pay(winner, payout);
    }

    /// @dev Pays HYPE, or keeps it for `to` to withdraw if their wallet won't take it (so nobody can block a settle).
    function _pay(address to, uint256 amount) private {
        (bool ok,) = to.call{value: amount, gas: 100_000}("");
        if (!ok) {
            owed[to] += amount;
            emit PayoutHeld(to, amount);
        }
    }
}
