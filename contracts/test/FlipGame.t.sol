// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {FlipFeeVault} from "../src/FlipFeeVault.sol";
import {FlipGame} from "../src/FlipGame.sol";

/// A wallet that refuses HYPE, to check a payout can't block a settle.
contract Refuser {
    function make(FlipGame g, bytes32 commit) external payable returns (uint256) {
        return g.create{value: msg.value}(commit, 1 hours);
    }

    function join(FlipGame g, uint256 id, uint8 side) external payable {
        g.join{value: msg.value}(id, side, keccak256("refuser"));
    }

    function withdrawOwed(FlipGame g) external {
        g.withdrawOwed();
    }

    receive() external payable {
        revert("no");
    }
}

contract FlipGameTest is Test {
    FlipFeeVault vault;
    FlipGame game;
    address owner = makeAddr("owner");
    address treasury = makeAddr("treasury");
    address maker = makeAddr("maker");
    address taker = makeAddr("taker");
    address other = makeAddr("other");
    uint16 constant CUT = 250; // 2.5%
    uint256 constant MIN = 0.01 ether;
    bytes32 constant SEED = keccak256("taker seed");

    function setUp() public {
        vault = new FlipFeeVault(owner, treasury);
        game = new FlipGame(owner, payable(address(vault)), CUT, MIN);
        vm.deal(maker, 100 ether);
        vm.deal(taker, 100 ether);
        vm.deal(other, 100 ether);
    }

    function _make(bytes32 secret, uint256 stake) internal returns (uint256) {
        bytes32 c = game.commitOf(maker, secret);
        vm.prank(maker);
        return game.create{value: stake}(c, 1 hours);
    }

    /// A secret for which the given seed lands on `coin`.
    function _secretFor(uint8 coin) internal view returns (bytes32 s) {
        for (uint256 i;; ++i) {
            s = keccak256(abi.encode("secret", i));
            if (game.coinFor(s, SEED) == coin) return s;
        }
    }

    function test_takerWinsWhenCoinMatchesCall() public {
        bytes32 secret = _secretFor(1);
        uint256 id = _make(secret, 1 ether);
        vm.prank(taker);
        game.join{value: 1 ether}(id, 1, SEED);
        uint256 before = taker.balance;
        vm.expectEmit(address(game));
        emit FlipGame.Revealed(id, secret);
        vm.prank(other); // anyone holding the secret can settle
        game.reveal(id, secret);
        FlipGame.Game memory g = game.getGame(id);
        assertEq(g.winner, taker);
        assertEq(g.coin, 1);
        assertEq(g.secret, secret);
        assertEq(uint8(g.state), uint8(FlipGame.State.Settled));
        assertEq(taker.balance - before, 1.95 ether);
        assertEq(address(vault).balance, 0.05 ether);
        assertEq(address(game).balance, 0);
        assertEq(game.totalWagered(), 2 ether);
        assertEq(game.gamesSettled(), 1);
    }

    function test_makerWinsWhenCoinMissesCall() public {
        bytes32 secret = _secretFor(0);
        uint256 id = _make(secret, 1 ether);
        vm.prank(taker);
        game.join{value: 1 ether}(id, 1, SEED);
        uint256 before = maker.balance;
        vm.prank(maker);
        game.reveal(id, secret);
        assertEq(game.getGame(id).winner, maker);
        assertEq(maker.balance - before, 1.95 ether);
    }

    function test_wrongSecretAndWrongStateRejected() public {
        bytes32 secret = keccak256("s");
        uint256 id = _make(secret, 1 ether);
        vm.expectRevert(FlipGame.NotJoined.selector);
        game.reveal(id, secret);
        vm.prank(taker);
        game.join{value: 1 ether}(id, 0, SEED);
        vm.expectRevert(FlipGame.BadSecret.selector);
        game.reveal(id, keccak256("guess"));
        // A commit made for another wallet doesn't open with the same secret.
        bytes32 c1 = game.commitOf(maker, keccak256("x"));
        vm.prank(other);
        uint256 id2 = game.create{value: 1 ether}(c1, 1 hours);
        vm.prank(taker);
        game.join{value: 1 ether}(id2, 0, SEED);
        vm.expectRevert(FlipGame.BadSecret.selector);
        game.reveal(id2, keccak256("x"));
    }

    function test_joinRules() public {
        uint256 id = _make(keccak256("s"), 1 ether);
        vm.prank(maker);
        vm.expectRevert(FlipGame.OwnGame.selector);
        game.join{value: 1 ether}(id, 0, SEED);
        vm.prank(taker);
        vm.expectRevert(abi.encodeWithSelector(FlipGame.WrongValue.selector, 1 ether));
        game.join{value: 0.5 ether}(id, 0, SEED);
        vm.prank(taker);
        vm.expectRevert(FlipGame.BadGame.selector);
        game.join{value: 1 ether}(id, 2, SEED);
        vm.prank(taker);
        game.join{value: 1 ether}(id, 0, SEED);
        vm.prank(other);
        vm.expectRevert(FlipGame.NotOpen.selector);
        game.join{value: 1 ether}(id, 1, SEED);
    }

    function test_createRules() public {
        bytes32 c = game.commitOf(maker, keccak256("s"));
        vm.startPrank(maker);
        vm.expectRevert(FlipGame.BadGame.selector);
        game.create{value: 0.001 ether}(c, 1 hours); // below the minimum stake
        vm.expectRevert(FlipGame.BadGame.selector);
        game.create{value: 1 ether}(c, 1 minutes); // reveal window too short
        vm.expectRevert(FlipGame.BadGame.selector);
        game.create{value: 1 ether}(c, 3 days); // too long
        game.create{value: 1 ether}(c, 1 hours);
        vm.expectRevert(FlipGame.CommitUsed.selector); // a secret can't be reused
        game.create{value: 1 ether}(c, 1 hours);
        vm.stopPrank();
        assertEq(game.getGame(0).makerIndex, 0);
        bytes32 c2 = game.commitOf(maker, keccak256("t"));
        vm.prank(maker);
        game.create{value: 1 ether}(c2, 1 hours);
        assertEq(game.getGame(1).makerIndex, 1);
        assertEq(game.gamesMadeCount(maker), 2);
    }

    function test_forfeitAfterRevealWindow() public {
        bytes32 secret = _secretFor(0); // the maker would win...
        uint256 id = _make(secret, 2 ether);
        vm.prank(taker);
        game.join{value: 2 ether}(id, 1, SEED);
        vm.warp(block.timestamp + 1 hours - 1);
        vm.expectRevert(abi.encodeWithSelector(FlipGame.RevealWindowOpen.selector, block.timestamp + 1));
        game.claimForfeit(id);
        vm.warp(block.timestamp + 1);
        uint256 before = taker.balance;
        vm.prank(other);
        game.claimForfeit(id); // ...but didn't reveal in time, so the taker takes the pot
        FlipGame.Game memory g = game.getGame(id);
        assertTrue(g.forfeited);
        assertEq(g.winner, taker);
        assertEq(taker.balance - before, 3.9 ether);
        vm.expectRevert(FlipGame.NotJoined.selector);
        game.reveal(id, secret);
    }

    function test_cancelIsDelayedSoAJoinCantBeDodged() public {
        uint256 id = _make(keccak256("s"), 1 ether);
        vm.prank(taker);
        vm.expectRevert(FlipGame.NotMaker.selector);
        game.cancel(id);
        vm.prank(maker);
        game.cancel(id);
        vm.prank(maker);
        vm.expectRevert(FlipGame.Closing.selector);
        game.cancel(id);
        vm.expectRevert(abi.encodeWithSelector(FlipGame.NotClosedYet.selector, block.timestamp + 2 minutes));
        game.reclaim(id);
        // Still joinable during the delay.
        assertTrue(game.isJoinable(id));
        vm.prank(taker);
        game.join{value: 1 ether}(id, 0, SEED);
        vm.warp(block.timestamp + 3 minutes);
        vm.expectRevert(FlipGame.NotOpen.selector);
        game.reclaim(id);
    }

    function test_reclaimAfterCancel() public {
        uint256 id = _make(keccak256("s"), 1 ether);
        vm.prank(maker);
        game.cancel(id);
        vm.warp(block.timestamp + 2 minutes);
        assertFalse(game.isJoinable(id));
        vm.prank(taker);
        vm.expectRevert(FlipGame.NotOpen.selector);
        game.join{value: 1 ether}(id, 0, SEED);
        uint256 before = maker.balance;
        game.reclaim(id);
        assertEq(maker.balance - before, 1 ether);
        assertEq(address(vault).balance, 0); // no cut on a cancelled game
        vm.expectRevert(FlipGame.NotOpen.selector);
        game.reclaim(id);
    }

    function test_refusingWalletCantBlockSettle() public {
        Refuser r = new Refuser();
        vm.deal(address(r), 10 ether);
        // A secret that makes the refuser (calling tails with its own seed) win.
        bytes32 secret;
        for (uint256 i;; ++i) {
            secret = keccak256(abi.encode("r", i));
            if (game.coinFor(secret, keccak256("refuser")) == 1) break;
        }
        uint256 id = _make(secret, 1 ether);
        r.join{value: 1 ether}(game, id, 1);
        game.reveal(id, secret); // settles even though the winner refuses HYPE
        assertEq(game.getGame(id).winner, address(r));
        assertEq(game.owed(address(r)), 1.95 ether);
        assertEq(address(game).balance, 1.95 ether);
        vm.expectRevert(FlipGame.TransferFailed.selector);
        r.withdrawOwed(game);
        vm.expectRevert(FlipGame.NothingOwed.selector);
        game.withdrawOwed();
    }

    function test_settingsAndVault() public {
        vm.prank(owner);
        vm.expectRevert(FlipGame.InvalidConfig.selector);
        game.setSettings(501, MIN);
        vm.prank(owner);
        vm.expectRevert(FlipGame.InvalidConfig.selector);
        game.setSettings(CUT, 2 ether);
        vm.prank(other);
        vm.expectRevert();
        game.setSettings(0, 0);
        assertEq(game.payoutFor(1 ether), 1.95 ether);
        vm.prank(owner);
        game.setSettings(0, MIN);
        assertEq(game.payoutFor(1 ether), 2 ether);

        vm.prank(owner);
        game.setSettings(CUT, MIN);
        bytes32 secret = keccak256("s");
        uint256 id = _make(secret, 4 ether);
        vm.prank(taker);
        game.join{value: 4 ether}(id, 0, SEED);
        game.reveal(id, secret);
        vault.withdraw();
        assertEq(treasury.balance, 0.2 ether);
    }

    /// Whatever the stake, secret, seed and call, the HYPE adds up and the winner is the one the coin says.
    function testFuzz_settles(uint96 stake, bytes32 secret, bytes32 seed, uint8 side) public {
        stake = uint96(bound(stake, MIN, 40 ether));
        side = side % 2;
        bytes32 c3 = game.commitOf(maker, secret);
        vm.prank(maker);
        uint256 id = game.create{value: stake}(c3, 1 hours);
        vm.prank(taker);
        game.join{value: stake}(id, side, seed);
        uint256 m = maker.balance;
        uint256 t = taker.balance;
        game.reveal(id, secret);
        uint256 cut = (2 * uint256(stake) * CUT) / 10_000;
        bool takerWins = game.coinFor(secret, seed) == side;
        assertEq(game.getGame(id).winner, takerWins ? taker : maker);
        assertEq((maker.balance - m) + (taker.balance - t) + address(vault).balance, 2 * uint256(stake));
        assertEq(address(vault).balance, cut);
        assertEq(address(game).balance, 0);
    }
}
