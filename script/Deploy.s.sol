// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Script} from "forge-std/Script.sol";
import {console} from "forge-std/console.sol";
import {PayeeRegistry} from "../src/PayeeRegistry.sol";
import {InvoiceBook} from "../src/InvoiceBook.sol";
import {AgentVault} from "../src/AgentVault.sol";

/// @notice Deploys PayeeGuard to Aevum Testnet (44005).
///         tUSD8: 0x456569838f1d43009A91ebA4263147Afd7233483 (official, 6 decimals)
///         Run: forge script script/Deploy.s.sol --rpc-url aevum --broadcast --legacy
///         Env: OWNER_PRIVATE_KEY (deployer = vault owner)
contract Deploy is Script {
    address constant TUSD8 = 0x456569838f1d43009A91ebA4263147Afd7233483;

    function run() external {
        uint256 pk = vm.envUint("OWNER_PRIVATE_KEY");
        vm.startBroadcast(pk);
        PayeeRegistry registry = new PayeeRegistry();
        InvoiceBook book = new InvoiceBook();
        AgentVault vault = new AgentVault(TUSD8, address(registry), address(book));
        book.setVault(address(vault));
        vm.stopBroadcast();
        console.log("PayeeRegistry:", address(registry));
        console.log("InvoiceBook:", address(book));
        console.log("AgentVault:", address(vault));
        console.log("Owner:", vm.addr(pk));
    }
}
