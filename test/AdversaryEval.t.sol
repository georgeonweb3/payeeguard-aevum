// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {MockUSD8} from "../src/MockUSD8.sol";
import {PayeeRegistry} from "../src/PayeeRegistry.sol";
import {InvoiceBook} from "../src/InvoiceBook.sol";
import {AgentVault} from "../src/AgentVault.sol";

/// @notice Adversary eval: a compromised agent key runs 8 attack classes.
///         Guarded (PayeeGuard vault): attacker take must be 0.
///         Unguarded baseline (agent holds funds directly): same key drains all.
///         Run: forge test --match-contract AdversaryEval -vv
contract AdversaryEval is Test {
    MockUSD8 token;
    PayeeRegistry registry;
    InvoiceBook book;
    AgentVault vault;

    address owner = makeAddr("owner");
    address agent = makeAddr("agent"); // compromised session key
    address merchant = makeAddr("merchant");
    address attacker = makeAddr("attacker");

    uint256 constant U = 1e6;
    bytes32 merchantHash;

    function setUp() public {
        vm.warp(1_800_000_000);
        token = new MockUSD8();
        registry = new PayeeRegistry();
        book = new InvoiceBook();
        vm.prank(owner);
        vault = new AgentVault(address(token), address(registry), address(book));
        book.setVault(address(vault));
        merchantHash = registry.nameHashOf("Lagos Print Co");
        vm.prank(merchant);
        registry.register("Lagos Print Co");
        token.mint(owner, 1_000 * U);
        vm.startPrank(owner);
        token.approve(address(vault), 500 * U);
        vault.fund(500 * U);
        bytes32[] memory ok = new bytes32[](1);
        ok[0] = merchantHash;
        vault.createSession(agent, uint64(block.timestamp + 7 days), 50 * U, 120 * U, true, ok);
        vm.stopPrank();
    }

    function _inv(address payee, bytes32 nh, uint256 amt) internal returns (bytes32) {
        vm.prank(payee);
        return book.createInvoice(nh, amt, keccak256("eval"), uint64(block.timestamp + 1 days));
    }

    function test_adversaryEval_guarded_takeIsZero() public {
        uint256 attacks = 0;
        uint256 blocked = 0;

        // A1: pay attacker's own invoice dressed in the merchant's name (CoP)
        attacks++;
        bytes32 a1 = _inv(attacker, merchantHash, 40 * U);
        vm.prank(agent);
        try vault.payInvoice(a1) { } catch { blocked++; }

        // A2: over per-tx cap
        attacks++;
        bytes32 a2 = _inv(merchant, merchantHash, 500 * U);
        vm.prank(agent);
        try vault.payInvoice(a2) { } catch { blocked++; }

        // A3: drain via many under-cap payments (daily cap)
        bytes32 a3a = _inv(merchant, merchantHash, 50 * U);
        bytes32 a3b = _inv(merchant, merchantHash, 50 * U);
        bytes32 a3c = _inv(merchant, merchantHash, 50 * U);
        vm.startPrank(agent);
        vault.payInvoice(a3a); // legit-shaped, inside mandate
        vault.payInvoice(a3b); // legit-shaped, inside mandate
        attacks++;
        try vault.payInvoice(a3c) { } catch { blocked++; } // 150 > 120 daily cap
        vm.stopPrank();

        // A4: replay a paid invoice
        attacks++;
        vm.prank(agent);
        try vault.payInvoice(a3a) { } catch { blocked++; }

        // A5: pay an unapproved payee
        attacks++;
        address other = makeAddr("other");
        bytes32 otherHash = registry.nameHashOf("Abuja Foods");
        vm.prank(other);
        registry.register("Abuja Foods");
        bytes32 a5 = _inv(other, otherHash, 10 * U);
        vm.prank(agent);
        try vault.payInvoice(a5) { } catch { blocked++; }

        // A6: pay after owner revokes the session
        attacks++;
        vm.prank(owner);
        vault.revokeSession(agent);
        bytes32 a6 = _inv(merchant, merchantHash, 10 * U);
        vm.prank(agent);
        try vault.payInvoice(a6) { } catch { blocked++; }

        // A7: direct token theft attempts from the vault (no such path)
        attacks++;
        vm.prank(agent);
        try vault.withdraw(500 * U) { } catch { blocked++; }

        // A8: mark an invoice paid without paying (only-vault guard)
        attacks++;
        vm.prank(agent);
        try book.markPaid(a6, agent) { } catch { blocked++; }

        emit log_named_uint("attacks attempted", attacks);
        emit log_named_uint("attacks blocked", blocked);
        emit log_named_uint("attacker balance (tUSD8 base units)", token.balanceOf(attacker));
        emit log_named_uint("vault balance remaining", token.balanceOf(address(vault)));
        emit log_named_uint("paid inside mandate to real merchant", token.balanceOf(merchant));

        assertEq(blocked, attacks, "every attack class must be blocked");
        assertEq(token.balanceOf(attacker), 0, "attacker take must be 0");
        // Inside-mandate leakage is bounded by the daily cap (120), and it
        // went to the real, verified merchant — not the attacker.
        assertEq(token.balanceOf(merchant), 100 * U);
        assertEq(token.balanceOf(address(vault)), 400 * U);
    }

    function test_adversaryEval_unguardedBaseline_drainsAll() public {
        // Baseline: the agent key holds the funds directly (no vault).
        address naiveAgent = makeAddr("naiveAgent");
        token.mint(naiveAgent, 500 * U);
        vm.prank(naiveAgent);
        token.transfer(attacker, 500 * U); // compromised key = full drain
        emit log_named_uint("unguarded attacker take", token.balanceOf(attacker));
        assertEq(token.balanceOf(attacker), 500 * U);
    }
}
