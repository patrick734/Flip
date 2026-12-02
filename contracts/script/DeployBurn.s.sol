// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Script, console2} from "forge-std/Script.sol";
import {IPoolManager} from "@uniswap/v4-core/src/interfaces/IPoolManager.sol";
import {IHooks} from "@uniswap/v4-core/src/interfaces/IHooks.sol";
import {PoolKey} from "@uniswap/v4-core/src/types/PoolKey.sol";
import {Currency} from "@uniswap/v4-core/src/types/Currency.sol";
import {BuybackAndBurnVault} from "../src/BuybackAndBurnVault.sol";
import {FlipFeeVault} from "../src/FlipFeeVault.sol";

/**
 * After $FLIP launches on Montra: deploys the buyback-and-burn vault for the $FLIP/HYPE pool and makes it the fee
 * vault's treasury, so every cut buys and burns $FLIP. Pool settings come from the pool's Initialize event.
 *
 * Montra's pool hook rejects a swap that stops partway at a price limit, so each burn must complete in full: batches
 * are kept small (MAX_BATCH) and the price limit wide (MAX_IMPACT_BPS, at most 15%). If a batch would ever move the
 * price further, the burn reverts and nothing is spent; the owner can then lower MAX_BATCH with setSettings.
 *
 *   TOKEN=0x… POOL_FEE=… TICK_SPACING=… HOOKS=0x… FEE_VAULT=0x… \
 *     forge script script/DeployBurn.s.sol --rpc-url <elysium rpc> --broadcast --account <keystore>
 */
contract DeployBurn is Script {
    IPoolManager constant POOL_MANAGER = IPoolManager(0xE2e105d3F7209A9DA11f83cCf3E7398a753823F1);

    function run() external returns (BuybackAndBurnVault burn) {
        address token = vm.envAddress("TOKEN");
        PoolKey memory key = PoolKey({
            currency0: Currency.wrap(address(0)),
            currency1: Currency.wrap(token),
            fee: uint24(vm.envUint("POOL_FEE")),
            tickSpacing: int24(vm.envInt("TICK_SPACING")),
            hooks: IHooks(vm.envAddress("HOOKS"))
        });
        BuybackAndBurnVault.Settings memory s = BuybackAndBurnVault.Settings({
            threshold: vm.envOr("THRESHOLD", uint256(0.2 ether)),
            maxBatch: vm.envOr("MAX_BATCH", uint256(1 ether)),
            cooldown: uint32(vm.envOr("COOLDOWN", uint256(30 minutes))),
            bountyBps: uint16(vm.envOr("BOUNTY_BPS", uint256(50))),
            bountyCap: vm.envOr("BOUNTY_CAP", uint256(0.05 ether)),
            maxImpactBps: uint16(vm.envOr("MAX_IMPACT_BPS", uint256(1500)))
        });
        vm.startBroadcast();
        burn = new BuybackAndBurnVault(POOL_MANAGER, key, token, vm.envOr("OWNER", msg.sender), s);
        FlipFeeVault(payable(vm.envAddress("FEE_VAULT"))).setTreasury(address(burn));
        vm.stopBroadcast();
        console2.log("BuybackAndBurnVault:", address(burn));
    }
}
