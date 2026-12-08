// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Script, console2} from "forge-std/Script.sol";
import {SettleFlowAccount} from "../src/SettleFlowAccount.sol";
import {IEntryPoint} from "account-abstraction/interfaces/IEntryPoint.sol";

contract DeploySettleFlowAccount is Script {
    function run() external returns (SettleFlowAccount account) {
        address owner = vm.envAddress("OWNER");

        IEntryPoint entryPoint = IEntryPoint(vm.envAddress("ENTRY_POINT"));

        vm.startBroadcast();

        account = new SettleFlowAccount(entryPoint, owner);

        vm.stopBroadcast();

        console2.log("Smart Account:", address(account));
        console2.log("Owner:", account.owner());
        console2.log("EntryPoint:", address(account.entryPoint()));
    }
}
