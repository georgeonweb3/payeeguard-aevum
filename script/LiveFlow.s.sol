// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Script} from "forge-std/Script.sol";
import {console} from "forge-std/console.sol";
import {PayeeRegistry} from "../src/PayeeRegistry.sol";
import {InvoiceBook} from "../src/InvoiceBook.sol";
import {AgentVault} from "../src/AgentVault.sol";

interface IERC20Min {
    function approve(address spender, uint256 amount) external returns (bool);
    function balanceOf(address a) external view returns (uint256);
}

/// @notice Live demo flow on Aevum Testnet, in small tUSD8 amounts
///         (the Discord faucet grants 5 tUSD8):
///         0. Owner shares gas dust with merchant + agent
///         1. Merchant registers "Lagos Print Co" and issues 2 invoices
///         2. Owner funds the vault (4 tUSD8) and opens an agent session
///            (per-tx cap 2, daily cap 3, 7-day expiry, payee-restricted)
///         3. Agent pays invoice #1 (1.5 tUSD8)
///         4. Owner revokes the session; pre-flight on invoice #2 must
///            report reason 2 (revoked). The on-chain revert transaction
///            is sent separately (eval/run-live-attacks.sh) so this
///            script itself succeeds.
///         Env: OWNER_PRIVATE_KEY, AGENT_PRIVATE_KEY, MERCHANT_PRIVATE_KEY,
///              REGISTRY, BOOK, VAULT
contract LiveFlow is Script {
    address constant TUSD8 = 0x456569838f1d43009A91ebA4263147Afd7233483;
    uint256 constant U = 1e6;

    PayeeRegistry registry;
    InvoiceBook book;
    AgentVault vault;
    uint256 ownerPk;
    uint256 agentPk;
    uint256 merchantPk;
    bytes32 merchantHash;
    bytes32 inv1;
    bytes32 inv2;

    function run() external {
        registry = PayeeRegistry(vm.envAddress("REGISTRY"));
        book = InvoiceBook(vm.envAddress("BOOK"));
        vault = AgentVault(vm.envAddress("VAULT"));
        ownerPk = vm.envUint("OWNER_PRIVATE_KEY");
        agentPk = vm.envUint("AGENT_PRIVATE_KEY");
        merchantPk = vm.envUint("MERCHANT_PRIVATE_KEY");
        merchantHash = registry.nameHashOf("Lagos Print Co");

        _gasDust();
        _merchantSetup();
        _ownerSetup();
        _agentPays();
        _revokeAndCheck();
    }

    function _gasDust() internal {
        vm.startBroadcast(ownerPk);
        (bool s1,) = vm.addr(agentPk).call{value: 0.05 ether}("");
        (bool s2,) = vm.addr(merchantPk).call{value: 0.05 ether}("");
        require(s1 && s2, "gas dust failed");
        vm.stopBroadcast();
    }

    function _merchantSetup() internal {
        vm.startBroadcast(merchantPk);
        registry.register("Lagos Print Co");
        inv1 = book.createInvoice(merchantHash, 15 * U / 10, keccak256("order-1001"), uint64(block.timestamp + 2 days));
        inv2 = book.createInvoice(merchantHash, 1 * U, keccak256("order-1002"), uint64(block.timestamp + 2 days));
        vm.stopBroadcast();
        console.log("invoice1:", vm.toString(inv1));
        console.log("invoice2:", vm.toString(inv2));
    }

    function _ownerSetup() internal {
        vm.startBroadcast(ownerPk);
        IERC20Min(TUSD8).approve(address(vault), 4 * U);
        vault.fund(4 * U);
        bytes32[] memory ok = new bytes32[](1);
        ok[0] = merchantHash;
        vault.createSession(vm.addr(agentPk), uint64(block.timestamp + 7 days), 2 * U, 3 * U, true, ok);
        vm.stopBroadcast();
    }

    function _agentPays() internal {
        vm.startBroadcast(agentPk);
        bytes32 root = vault.payInvoice(inv1);
        vm.stopBroadcast();
        console.log("paid invoice1, receiptRoot:", vm.toString(root));
        console.log("merchant tUSD8 balance:", IERC20Min(TUSD8).balanceOf(vm.addr(merchantPk)));
    }

    function _revokeAndCheck() internal {
        vm.startBroadcast(ownerPk);
        vault.revokeSession(vm.addr(agentPk));
        vm.stopBroadcast();
        (bool okPre, uint8 reason) = vault.preflight(vm.addr(agentPk), inv2);
        console.log("preflight after revoke ok:", okPre);
        console.log("preflight reason (2=revoked):", reason);
        console.log("receiptRoot:", vm.toString(vault.receiptRoot()));
        console.log("paymentCount:", vault.paymentCount());
    }
}
