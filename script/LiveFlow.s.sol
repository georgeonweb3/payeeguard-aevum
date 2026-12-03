// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Script} from "forge-std/Script.sol";
import {console} from "forge-std/console.sol";
import {PayeeRegistry} from "../src/PayeeRegistry.sol";
import {InvoiceBook} from "../src/InvoiceBook.sol";
import {AgentVault} from "../src/AgentVault.sol";

interface IERC20Min {
    function approve(address spender, uint256 amount) external returns (bool);
    function transfer(address to, uint256 amount) external returns (bool);
    function balanceOf(address a) external view returns (uint256);
}

/// @notice Live demo flow on Aevum Testnet, in small tUSD8 amounts
///         (the Discord faucet grants 5 tUSD8):
///         1. Merchant registers "Lagos Print Co" (Confirmation of Payee)
///         2. Owner funds the vault with 4 tUSD8 and opens an agent session
///            (per-tx cap 2, daily cap 3, 7-day expiry, payee-restricted)
///         3. Merchant issues invoice #1 for 1.5 tUSD8; the agent pays it
///         4. Attack A: agent tries to pay the attacker's lookalike invoice
///            (CoP must revert) — attempted via a separate script step
///         5. Owner revokes the session; the agent's next payment reverts
///         Every step prints its tx hash via the broadcast receipts.
///         Env: OWNER_PRIVATE_KEY, AGENT_PRIVATE_KEY, MERCHANT_PRIVATE_KEY,
///              REGISTRY, BOOK, VAULT (addresses from Deploy)
contract LiveFlow is Script {
    address constant TUSD8 = 0x456569838f1d43009A91ebA4263147Afd7233483;
    uint256 constant U = 1e6;

    function run() external {
        PayeeRegistry registry = PayeeRegistry(vm.envAddress("REGISTRY"));
        InvoiceBook book = InvoiceBook(vm.envAddress("BOOK"));
        AgentVault vault = AgentVault(vm.envAddress("VAULT"));
        uint256 ownerPk = vm.envUint("OWNER_PRIVATE_KEY");
        uint256 agentPk = vm.envUint("AGENT_PRIVATE_KEY");
        uint256 merchantPk = vm.envUint("MERCHANT_PRIVATE_KEY");
        address agent = vm.addr(agentPk);
        address merchant = vm.addr(merchantPk);

        bytes32 merchantHash = registry.nameHashOf("Lagos Print Co");

        // 0. Owner shares faucet gas dust so merchant + agent can transact
        vm.startBroadcast(ownerPk);
        (bool s1,) = agent.call{value: 0.05 ether}("");
        (bool s2,) = merchant.call{value: 0.05 ether}("");
        require(s1 && s2, "gas dust failed");
        vm.stopBroadcast();

        // 1. Merchant registers its payee name
        vm.startBroadcast(merchantPk);
        registry.register("Lagos Print Co");
        // 2a. Merchant issues invoice #1 (1.5 tUSD8) and invoice #2 (1 tUSD8)
        bytes32 inv1 = book.createInvoice(merchantHash, 15 * U / 10, keccak256("order-1001"), uint64(block.timestamp + 2 days));
        bytes32 inv2 = book.createInvoice(merchantHash, 1 * U, keccak256("order-1002"), uint64(block.timestamp + 2 days));
        vm.stopBroadcast();
        console.log("invoice1:", vm.toString(inv1));
        console.log("invoice2:", vm.toString(inv2));

        // 2b. Owner funds vault (4 tUSD8) + opens the agent session
        vm.startBroadcast(ownerPk);
        IERC20Min(TUSD8).approve(address(vault), 4 * U);
        vault.fund(4 * U);
        bytes32[] memory ok = new bytes32[](1);
        ok[0] = merchantHash;
        vault.createSession(agent, uint64(block.timestamp + 7 days), 2 * U, 3 * U, true, ok);
        vm.stopBroadcast();

        // 3. Agent pays invoice #1
        vm.startBroadcast(agentPk);
        bytes32 root = vault.payInvoice(inv1);
        vm.stopBroadcast();
        console.log("paid invoice1, receiptRoot:", vm.toString(root));
        console.log("merchant tUSD8 balance:", IERC20Min(TUSD8).balanceOf(merchant));

        // 5. Owner revokes; agent's attempt on invoice #2 must revert
        //    (run as a simulation here so the script itself succeeds;
        //     the on-chain revert tx is sent by the attack script)
        vm.startBroadcast(ownerPk);
        vault.revokeSession(agent);
        vm.stopBroadcast();
        (bool okPre, uint8 reason) = vault.preflight(agent, inv2);
        console.log("preflight after revoke ok:", okPre);
        console.log("preflight reason (2=revoked):", reason);
        console.log("receiptRoot:", vm.toString(vault.receiptRoot()));
        console.log("paymentCount:", vault.paymentCount());
    }
}
