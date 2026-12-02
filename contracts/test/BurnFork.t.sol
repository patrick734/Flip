// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {BuybackAndBurnVault} from "../src/BuybackAndBurnVault.sol";
import {FlipFeeVault} from "../src/FlipFeeVault.sol";

/// Runs the buyback-and-burn against the live $FLIP pool on a fork of Elysium. Skipped unless ELYSIUM_RPC_URL is set.
///   ELYSIUM_RPC_URL=https://rpc.elysium.kinetiq.xyz forge test --match-contract BurnFork -vv
contract BurnForkTest is Test {
    IPoolManager constant PM = IPoolManager(0xE2e105d3F7209A9DA11f83cCf3E7398a753823F1);
    address constant FLIP = 0x8229c519F1aD02C784C9fbacdAf86993Aa342539;
    address constant HOOK = 0x6b1216A40B65c83e9c9e18a562C446697B8cf8EC;
    FlipFeeVault constant FEE_VAULT = FlipFeeVault(payable(0x419489b21Fe4F72Cf3C20c7E2A4D9bb2c6a9fede));
    address constant OWNER = 0xa3ee4d303BD1209b919108ba04A26E8f97E74413;
    address constant DEAD = 0x000000000000000000000000000000000000dEaD;

    function setUp() public {
        string memory url = vm.envOr("ELYSIUM_RPC_URL", string(""));
        if (bytes(url).length == 0) vm.skip(true);
        vm.createSelectFork(url);
    }

    /// The settings DeployBurn.s.sol uses: 3 HYPE of cuts waiting, burned 1 HYPE per batch.
    function test_deploySettings() public {
        BuybackAndBurnVault burn = _setUp(1500, 1 ether);
        vm.deal(address(FEE_VAULT), 3 ether);
        FEE_VAULT.withdraw();
        _trigger(burn);
        assertApproxEqAbs(address(burn).balance, 2 ether, 0.01 ether); // one batch spent, the rest waits
        vm.expectRevert();
        burn.triggerBurn(0); // cooldown
        vm.warp(block.timestamp + 30 minutes);
        _trigger(burn);
    }

    /// Why the limit is wide: Montra's hook rejects a swap that stops partway at a price limit.
    function test_hookRejectsAPartialFill() public {
        BuybackAndBurnVault burn = _setUp(300, 1 ether);
        vm.deal(address(FEE_VAULT), 1 ether);
        FEE_VAULT.withdraw();
        vm.expectRevert();
        burn.triggerBurn(0);
    }

    function _setUp(uint16 impact, uint256 maxBatch) internal returns (BuybackAndBurnVault burn) {
        PoolKey memory key = PoolKey({
            currency0: Currency.wrap(address(0)),
            currency1: Currency.wrap(FLIP),
            fee: 8388608,
            tickSpacing: 200,
            hooks: IHooks(HOOK)
        });
        BuybackAndBurnVault.Settings memory s = BuybackAndBurnVault.Settings({
            threshold: 0.2 ether,
            maxBatch: maxBatch,
            cooldown: 30 minutes,
            bountyBps: 50,
            bountyCap: 0.05 ether,
            maxImpactBps: impact
        });
        vm.prank(OWNER);
        burn = new BuybackAndBurnVault(PM, key, FLIP, OWNER, s);
        vm.prank(OWNER);
        FEE_VAULT.setTreasury(address(burn));
    }

    function _trigger(BuybackAndBurnVault burn) internal {
        uint256 deadBefore = IERC20(FLIP).balanceOf(DEAD);
        uint256 hypeBefore = address(burn).balance;
        address caller = makeAddr("caller");
        vm.prank(caller);
        uint256 got = burn.triggerBurn(0);
        emit log_named_decimal_uint("FLIP burned", got, 18);
        emit log_named_decimal_uint("HYPE spent incl. bounty", hypeBefore - address(burn).balance, 18);
        emit log_named_decimal_uint("caller bounty", caller.balance, 18);
        assertGt(got, 0);
        assertEq(IERC20(FLIP).balanceOf(DEAD) - deadBefore, got);
        assertEq(IERC20(FLIP).balanceOf(address(burn)), 0);
    }
}
