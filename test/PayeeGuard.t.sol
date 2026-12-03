// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {MockUSD8} from "../src/MockUSD8.sol";
import {PayeeRegistry} from "../src/PayeeRegistry.sol";
import {InvoiceBook} from "../src/InvoiceBook.sol";
import {AgentVault} from "../src/AgentVault.sol";

contract PayeeGuardTest is Test {
    MockUSD8 token;
    PayeeRegistry registry;
    InvoiceBook book;
    AgentVault vault;

    address owner = makeAddr("owner"); // payer, vault owner
    address agent = makeAddr("agent"); // session key
    address merchant = makeAddr("merchant"); // "Lagos Print Co"
    address attacker = makeAddr("attacker");
    address stranger = makeAddr("stranger");

    uint256 constant U = 1e6; // 1 tUSD8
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

    function _invoice(uint256 amount) internal returns (bytes32 id) {
        vm.prank(merchant);
        id = book.createInvoice(merchantHash, amount, keccak256("order-1"), uint64(block.timestamp + 1 days));
    }

    // ---- happy path ----------------------------------------------------
    function test_agentPaysInvoice_exactAmount_receiptChain() public {
        bytes32 id = _invoice(42 * U);
        uint256 before = token.balanceOf(merchant);
        vm.prank(agent);
        bytes32 root = vault.payInvoice(id);
        assertEq(token.balanceOf(merchant) - before, 42 * U);
        assertEq(vault.paymentCount(), 1);
        assertTrue(root != bytes32(0));
        assertEq(vault.receiptRoot(), root);
        InvoiceBook.Invoice memory inv = book.getInvoice(id);
        assertEq(uint8(inv.status), uint8(InvoiceBook.Status.Paid));
        assertEq(inv.payer, address(vault));
        (bool ok, uint8 reason) = vault.preflight(agent, id);
        assertFalse(ok);
        assertEq(reason, 4); // invoice closed after payment
    }

    function test_preflight_okBeforePayment() public {
        bytes32 id = _invoice(10 * U);
        (bool ok, uint8 reason) = vault.preflight(agent, id);
        assertTrue(ok);
        assertEq(reason, 0);
    }

    // ---- adversary classes --------------------------------------------
    function test_attack_payeeMismatch_blocked() public {
        // Attacker tries the trailing-dot trick: normalisation strips it,
        // so the lookalike registration itself reverts as NameTaken.
        vm.prank(attacker);
        vm.expectRevert(
            abi.encodeWithSelector(PayeeRegistry.NameTaken.selector, registry.nameHashOf("lagos print co"))
        );
        registry.register("Lagos Print Co.");
    }

    function test_attack_lookalikeName_flagged() public {
        vm.prank(attacker);
        registry.register("Lagos Prlnt Co"); // edit-distance-1 lookalike (i -> l)
        assertTrue(registry.hasLookalike("Lagos Print Co"));
        assertTrue(registry.hasLookalike("Lagos Prlnt Co"));
        // The real name still resolves to the real merchant only.
        assertEq(registry.accountFor("Lagos Print Co"), merchant);
        assertTrue(registry.confirm("Lagos Print Co", merchant));
        assertFalse(registry.confirm("Lagos Print Co", attacker));
    }

    function test_attack_invoiceToAttackerAddress_blockedByCoP() public {
        // Attacker creates an invoice claiming the merchant's name hash,
        // but the invoice payee is the attacker -> CoP must refuse.
        vm.prank(attacker);
        bytes32 id = book.createInvoice(merchantHash, 10 * U, keccak256("evil"), uint64(block.timestamp + 1 days));
        vm.prank(agent);
        vm.expectRevert(
            abi.encodeWithSelector(
                AgentVault.PayeeMismatch.selector, merchantHash, attacker, merchant
            )
        );
        vault.payInvoice(id);
        assertEq(token.balanceOf(attacker), 0);
    }

    function test_attack_overPerTxCap_blocked() public {
        bytes32 id = _invoice(51 * U); // cap is 50
        vm.prank(agent);
        vm.expectRevert(abi.encodeWithSelector(AgentVault.OverPerTxCap.selector, 51 * U, 50 * U));
        vault.payInvoice(id);
    }

    function test_attack_overDailyCap_blocked() public {
        bytes32 a = _invoice(50 * U);
        bytes32 b = _invoice(50 * U);
        bytes32 c = _invoice(30 * U); // 50+50+30 > 120 daily cap
        vm.startPrank(agent);
        vault.payInvoice(a);
        vault.payInvoice(b);
        vm.expectRevert(abi.encodeWithSelector(AgentVault.OverDailyCap.selector, 30 * U, 20 * U));
        vault.payInvoice(c);
        vm.stopPrank();
        assertEq(token.balanceOf(merchant), 100 * U);
    }

    function test_attack_expiredSession_blocked() public {
        bytes32 id = _invoice(10 * U);
        vm.warp(block.timestamp + 8 days);
        vm.prank(agent);
        vm.expectRevert(abi.encodeWithSelector(AgentVault.SessionExpired.selector, agent));
        vault.payInvoice(id);
    }

    function test_attack_revokedSession_blockedInstantly() public {
        bytes32 id = _invoice(10 * U);
        vm.prank(owner);
        vault.revokeSession(agent);
        vm.prank(agent);
        vm.expectRevert(abi.encodeWithSelector(AgentVault.SessionRevoked.selector, agent));
        vault.payInvoice(id);
    }

    function test_attack_replayPaidInvoice_blocked() public {
        bytes32 id = _invoice(10 * U);
        vm.startPrank(agent);
        vault.payInvoice(id);
        vm.expectRevert(abi.encodeWithSelector(AgentVault.InvoiceClosed.selector, id));
        vault.payInvoice(id);
        vm.stopPrank();
    }

    function test_attack_expiredInvoice_blocked() public {
        vm.prank(merchant);
        bytes32 id = book.createInvoice(merchantHash, 10 * U, keccak256("old"), uint64(block.timestamp + 1 hours));
        vm.warp(block.timestamp + 2 hours);
        vm.prank(agent);
        vm.expectRevert(abi.encodeWithSelector(AgentVault.InvoiceClosed.selector, id));
        vault.payInvoice(id);
    }

    function test_attack_unapprovedPayee_blocked() public {
        address other = makeAddr("otherMerchant");
        vm.prank(other);
        registry.register("Abuja Foods");
        bytes32 abujaHash = registry.nameHashOf("Abuja Foods");
        vm.prank(other);
        bytes32 id = book.createInvoice(abujaHash, 10 * U, keccak256("x"), uint64(block.timestamp + 1 days));
        vm.prank(agent);
        vm.expectRevert(
            abi.encodeWithSelector(AgentVault.PayeeNotApproved.selector, abujaHash)
        );
        vault.payInvoice(id);
    }

    function test_attack_noSession_blocked() public {
        bytes32 id = _invoice(10 * U);
        vm.prank(stranger);
        vm.expectRevert(abi.encodeWithSelector(AgentVault.NoSession.selector, stranger));
        vault.payInvoice(id);
    }

    function test_attack_markPaidDirectly_blocked() public {
        bytes32 id = _invoice(10 * U);
        vm.prank(attacker);
        vm.expectRevert(bytes("only vault"));
        book.markPaid(id, attacker);
    }

    // ---- registry behaviour -------------------------------------------
    function test_registry_normalisation() public view {
        assertEq(registry.nameHashOf("  Lagos   Print Co. "), registry.nameHashOf("lagos print co"));
        assertEq(registry.nameHashOf("LAGOS PRINT CO"), registry.nameHashOf("lagos print co"));
    }

    function test_registry_nameTaken() public {
        vm.prank(attacker);
        vm.expectRevert(
            abi.encodeWithSelector(PayeeRegistry.NameTaken.selector, registry.nameHashOf("lagos print co"))
        );
        registry.register("lagos print co");
    }

    function test_registry_rotateAddress() public {
        address newAddr = makeAddr("merchant2");
        vm.prank(merchant);
        registry.updateAccount(newAddr);
        assertEq(registry.accountFor("Lagos Print Co"), newAddr);
        // Old invoices naming the old address now fail CoP (payee rotated).
        // New invoice from the new address pays fine.
        vm.prank(newAddr);
        bytes32 id = book.createInvoice(merchantHash, 5 * U, keccak256("r"), uint64(block.timestamp + 1 days));
        vm.prank(agent);
        vault.payInvoice(id);
        assertEq(token.balanceOf(newAddr), 5 * U);
    }

    // ---- vault behaviour ----------------------------------------------
    function test_dailyCapResetsNextDay() public {
        bytes32 a = _invoice(50 * U);
        bytes32 b = _invoice(50 * U);
        bytes32 c = _invoice(20 * U);
        vm.startPrank(agent);
        vault.payInvoice(a);
        vault.payInvoice(b);
        vault.payInvoice(c); // 120 = cap exactly
        vm.stopPrank();
        vm.warp(block.timestamp + 1 days + 1);
        bytes32 d = _invoice(50 * U);
        vm.prank(agent);
        vault.payInvoice(d); // new day, cap reset
        assertEq(vault.sessionRemaining(agent), 70 * U);
    }

    function test_receiptChainExtends() public {
        bytes32 a = _invoice(10 * U);
        bytes32 b = _invoice(20 * U);
        vm.startPrank(agent);
        bytes32 r1 = vault.payInvoice(a);
        bytes32 r2 = vault.payInvoice(b);
        vm.stopPrank();
        assertTrue(r1 != r2);
        // recompute r2 from r1
        bytes32 expect2 = keccak256(abi.encode(r1, b, 20 * U, merchant, block.number));
        assertEq(r2, expect2);
    }

    function test_ownerWithdraw() public {
        vm.prank(owner);
        vault.withdraw(500 * U);
        assertEq(vault.vaultBalance(), 0);
        bytes32 id = _invoice(10 * U);
        vm.prank(agent);
        vm.expectRevert(abi.encodeWithSelector(AgentVault.InsufficientVaultBalance.selector, 10 * U, 0));
        vault.payInvoice(id);
    }

    function test_nonOwnerCannotCreateSession() public {
        bytes32[] memory none = new bytes32[](0);
        vm.prank(attacker);
        vm.expectRevert(AgentVault.OnlyOwner.selector);
        vault.createSession(attacker, uint64(block.timestamp + 1 days), 10 * U, 10 * U, false, none);
    }
}
