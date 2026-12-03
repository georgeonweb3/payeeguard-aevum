// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;
import {Test} from "forge-std/Test.sol";
import {MockUSD8} from "../src/MockUSD8.sol";
import {PayeeRegistry} from "../src/PayeeRegistry.sol";
import {InvoiceBook} from "../src/InvoiceBook.sol";
import {AgentVault} from "../src/AgentVault.sol";
/// Mirrors LiveFlow steps against MockUSD8 to rehearse the script logic.
contract ScriptRehearsal is Test {
    function test_liveFlowRehearsal() public {
        vm.warp(1_800_000_000);
        MockUSD8 token = new MockUSD8();
        PayeeRegistry registry = new PayeeRegistry();
        InvoiceBook book = new InvoiceBook();
        address owner = makeAddr("owner");
        address agent = makeAddr("agent");
        address merchant = makeAddr("merchant");
        vm.prank(owner);
        AgentVault vault = new AgentVault(address(token), address(registry), address(book));
        book.setVault(address(vault));
        bytes32 mh = registry.nameHashOf("Lagos Print Co");
        vm.startPrank(merchant);
        registry.register("Lagos Print Co");
        bytes32 inv1 = book.createInvoice(mh, 15e5, keccak256("order-1001"), uint64(block.timestamp + 2 days));
        bytes32 inv2 = book.createInvoice(mh, 1e6, keccak256("order-1002"), uint64(block.timestamp + 2 days));
        vm.stopPrank();
        token.mint(owner, 5e6);
        vm.startPrank(owner);
        token.approve(address(vault), 4e6);
        vault.fund(4e6);
        bytes32[] memory ok = new bytes32[](1); ok[0] = mh;
        vault.createSession(agent, uint64(block.timestamp + 7 days), 2e6, 3e6, true, ok);
        vm.stopPrank();
        vm.prank(agent);
        vault.payInvoice(inv1);
        assertEq(token.balanceOf(merchant), 15e5);
        vm.prank(owner);
        vault.revokeSession(agent);
        (bool okPre, uint8 reason) = vault.preflight(agent, inv2);
        assertFalse(okPre); assertEq(reason, 2);
    }
}
