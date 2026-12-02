// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Script, console2} from "forge-std/Script.sol";
import {FlipFeeVault} from "../src/FlipFeeVault.sol";
import {FlipGame} from "../src/FlipGame.sol";

/**
 * Deploys Flip on Elysium mainnet: the fee vault and the game. The cut defaults to 2.5% of each pot and the minimum
 * stake to 0.01 HYPE. After $FLIP launches, run DeployBurn.s.sol and point the fee vault's treasury at the burn vault.
 *
 *   forge script script/Deploy.s.sol --rpc-url <elysium rpc> --broadcast --account <keystore>
 */
contract Deploy is Script {
    function run() external returns (FlipFeeVault vault, FlipGame game) {
        if (block.chainid != 99901 && !vm.envOr("ALLOW_OTHER_CHAIN", false)) {
            revert("Not Elysium mainnet (chain 99901)");
        }
        vm.startBroadcast();
        address owner = vm.envOr("OWNER", msg.sender);
        address treasury = vm.envOr("TREASURY", owner);
        vault = new FlipFeeVault(owner, treasury);
        game = new FlipGame(
            owner,
            payable(address(vault)),
            uint16(vm.envOr("CUT_BPS", uint256(250))),
            vm.envOr("MIN_STAKE", uint256(0.01 ether))
        );
        vm.stopBroadcast();
        console2.log("FlipFeeVault:", address(vault));
        console2.log("FlipGame:    ", address(game));
        console2.log("Owner:", owner, "Treasury:", treasury);
        console2.log("Deployed at block (approx):", block.number);
    }
}
