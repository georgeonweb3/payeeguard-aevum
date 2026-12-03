// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {PayeeRegistry} from "./PayeeRegistry.sol";
import {InvoiceBook} from "./InvoiceBook.sol";

interface IERC20 {
    function transfer(address to, uint256 amount) external returns (bool);
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
    function balanceOf(address account) external view returns (uint256);
}

/// @title AgentVault — spend-capped agent payments with Confirmation of Payee
/// @notice The payer funds this vault with tUSD8 and issues *sessions* to
///         agent keys. A session can pay invoices only inside hard limits:
///         per-transaction cap, daily cap, expiry, and an approved-payee
///         rule. The contract — deterministic code — owns every safety
///         decision. The agent (a script or an LLM) only proposes an
///         invoice id; it cannot move money any other way. The owner can
///         revoke a session instantly; the next payment attempt reverts.
///
/// Safety checks in `payInvoice`, in order (each refusal is a named error):
///   1. session exists and is not revoked      -> SessionRevoked / NoSession
///   2. session not expired                    -> SessionExpired
///   3. invoice open and unexpired             -> InvoiceClosed
///   4. Confirmation of Payee: the invoice's payee address equals the
///      address registered for the payee name the owner approved
///                                             -> PayeeMismatch
///   5. payee is on the session's approved set (when the session restricts
///      payees)                                -> PayeeNotApproved
///   6. amount <= per-transaction cap          -> OverPerTxCap
///   7. amount <= remaining daily cap          -> OverDailyCap
///   8. vault balance covers the amount        -> InsufficientVaultBalance
/// Only then does tUSD8 move, for the invoice's exact amount, and the
/// receipt hash chain extends: root = keccak256(prevRoot, invoiceId,
/// amount, payer, blockNumber) — a tamper-evident audit trail anyone can
/// recompute from events.
contract AgentVault {
    IERC20 public immutable token; // tUSD8 on Aevum
    PayeeRegistry public immutable registry;
    InvoiceBook public immutable book;
    address public immutable owner;

    struct Session {
        bool exists;
        bool revoked;
        uint64 expiresAt;
        uint256 perTxCap;
        uint256 dailyCap;
        uint256 spentToday;
        uint64 dayStart; // start of the current 24h window (unix day)
        bool restrictPayees; // if true, only approvedPayees may be paid
    }

    mapping(address => Session) public sessions; // agent key => session
    mapping(address => mapping(bytes32 => bool)) public approvedPayees; // agent => payeeNameHash => ok

    bytes32 public receiptRoot;
    uint256 public paymentCount;

    event SessionCreated(address indexed agent, uint64 expiresAt, uint256 perTxCap, uint256 dailyCap, bool restrictPayees);
    event SessionRevocation(address indexed agent);
    event PayeeApproved(address indexed agent, bytes32 indexed payeeNameHash);
    event PayeeRemoved(address indexed agent, bytes32 indexed payeeNameHash);
    event PaymentMade(
        bytes32 indexed invoiceId,
        address indexed agent,
        address indexed payee,
        uint256 amount,
        bytes32 receiptRoot
    );
    event Funded(address indexed from, uint256 amount);
    event Withdrawn(address indexed to, uint256 amount);

    error OnlyOwner();
    error NoSession(address agent);
    error SessionRevoked(address agent);
    error SessionExpired(address agent);
    error InvoiceClosed(bytes32 invoiceId);
    error PayeeMismatch(bytes32 payeeNameHash, address invoicePayee, address registered);
    error PayeeNotApproved(bytes32 payeeNameHash);
    error OverPerTxCap(uint256 amount, uint256 cap);
    error OverDailyCap(uint256 amount, uint256 remaining);
    error InsufficientVaultBalance(uint256 amount, uint256 balance);
    error TransferFailed();
    error BadSessionParams();

    modifier onlyOwner() {
        if (msg.sender != owner) revert OnlyOwner();
        _;
    }

    constructor(address token_, address registry_, address book_) {
        token = IERC20(token_);
        registry = PayeeRegistry(registry_);
        book = InvoiceBook(book_);
        owner = msg.sender;
    }

    // ---- funding -------------------------------------------------------
    function fund(uint256 amount) external {
        if (!token.transferFrom(msg.sender, address(this), amount)) revert TransferFailed();
        emit Funded(msg.sender, amount);
    }

    function withdraw(uint256 amount) external onlyOwner {
        if (!token.transfer(owner, amount)) revert TransferFailed();
        emit Withdrawn(owner, amount);
    }

    function vaultBalance() external view returns (uint256) {
        return token.balanceOf(address(this));
    }

    // ---- sessions ------------------------------------------------------
    function createSession(
        address agent,
        uint64 expiresAt,
        uint256 perTxCap,
        uint256 dailyCap,
        bool restrictPayees,
        bytes32[] calldata payeeNameHashes
    ) external onlyOwner {
        if (agent == address(0) || expiresAt <= block.timestamp || perTxCap == 0 || dailyCap < perTxCap) {
            revert BadSessionParams();
        }
        sessions[agent] = Session({
            exists: true,
            revoked: false,
            expiresAt: expiresAt,
            perTxCap: perTxCap,
            dailyCap: dailyCap,
            spentToday: 0,
            dayStart: uint64(block.timestamp / 1 days),
            restrictPayees: restrictPayees
        });
        for (uint256 i = 0; i < payeeNameHashes.length; i++) {
            approvedPayees[agent][payeeNameHashes[i]] = true;
            emit PayeeApproved(agent, payeeNameHashes[i]);
        }
        emit SessionCreated(agent, expiresAt, perTxCap, dailyCap, restrictPayees);
    }

    function revokeSession(address agent) external onlyOwner {
        if (!sessions[agent].exists) revert NoSession(agent);
        sessions[agent].revoked = true;
        emit SessionRevocation(agent);
    }

    function approvePayee(address agent, bytes32 payeeNameHash) external onlyOwner {
        approvedPayees[agent][payeeNameHash] = true;
        emit PayeeApproved(agent, payeeNameHash);
    }

    function removePayee(address agent, bytes32 payeeNameHash) external onlyOwner {
        approvedPayees[agent][payeeNameHash] = false;
        emit PayeeRemoved(agent, payeeNameHash);
    }

    // ---- the payment ---------------------------------------------------
    /// @notice The agent proposes an invoice; the contract decides.
    function payInvoice(bytes32 invoiceId) external returns (bytes32 newRoot) {
        Session storage s = sessions[msg.sender];
        if (!s.exists) revert NoSession(msg.sender);
        if (s.revoked) revert SessionRevoked(msg.sender);
        if (block.timestamp > s.expiresAt) revert SessionExpired(msg.sender);

        InvoiceBook.Invoice memory inv = book.getInvoice(invoiceId);
        if (inv.status != InvoiceBook.Status.Open || block.timestamp > inv.expiresAt) {
            revert InvoiceClosed(invoiceId);
        }

        // Confirmation of Payee: invoice payee must be the registered
        // account for the name on the invoice.
        (address registered,,,) = registry.payees(inv.payeeNameHash);
        if (registered == address(0) || registered != inv.payee) {
            revert PayeeMismatch(inv.payeeNameHash, inv.payee, registered);
        }
        if (s.restrictPayees && !approvedPayees[msg.sender][inv.payeeNameHash]) {
            revert PayeeNotApproved(inv.payeeNameHash);
        }

        if (inv.amount > s.perTxCap) revert OverPerTxCap(inv.amount, s.perTxCap);

        uint64 today = uint64(block.timestamp / 1 days);
        if (today != s.dayStart) {
            s.dayStart = today;
            s.spentToday = 0;
        }
        uint256 remaining = s.dailyCap - s.spentToday;
        if (inv.amount > remaining) revert OverDailyCap(inv.amount, remaining);

        uint256 bal = token.balanceOf(address(this));
        if (inv.amount > bal) revert InsufficientVaultBalance(inv.amount, bal);

        s.spentToday += inv.amount;
        book.markPaid(invoiceId, address(this));
        if (!token.transfer(inv.payee, inv.amount)) revert TransferFailed();

        paymentCount++;
        receiptRoot = keccak256(abi.encode(receiptRoot, invoiceId, inv.amount, inv.payee, block.number));
        newRoot = receiptRoot;
        emit PaymentMade(invoiceId, msg.sender, inv.payee, inv.amount, receiptRoot);
    }

    /// @notice Read-only pre-flight mirroring payInvoice's checks, for UI
    ///         plain-language warnings. Returns (ok, reasonCode):
    ///         0 ok · 1 no session · 2 revoked · 3 expired · 4 invoice closed
    ///         5 payee mismatch · 6 payee not approved · 7 over per-tx cap
    ///         8 over daily cap · 9 insufficient balance
    function preflight(address agent, bytes32 invoiceId) external view returns (bool ok, uint8 reason) {
        Session storage s = sessions[agent];
        if (!s.exists) return (false, 1);
        if (s.revoked) return (false, 2);
        if (block.timestamp > s.expiresAt) return (false, 3);
        InvoiceBook.Invoice memory inv = book.getInvoice(invoiceId);
        if (inv.status != InvoiceBook.Status.Open || block.timestamp > inv.expiresAt) return (false, 4);
        (address registered,,,) = registry.payees(inv.payeeNameHash);
        if (registered == address(0) || registered != inv.payee) return (false, 5);
        if (s.restrictPayees && !approvedPayees[agent][inv.payeeNameHash]) return (false, 6);
        if (inv.amount > s.perTxCap) return (false, 7);
        uint64 today = uint64(block.timestamp / 1 days);
        uint256 spent = today == s.dayStart ? s.spentToday : 0;
        if (inv.amount > s.dailyCap - spent) return (false, 8);
        if (inv.amount > token.balanceOf(address(this))) return (false, 9);
        return (true, 0);
    }

    function sessionRemaining(address agent) external view returns (uint256) {
        Session storage s = sessions[agent];
        if (!s.exists) return 0;
        uint64 today = uint64(block.timestamp / 1 days);
        uint256 spent = today == s.dayStart ? s.spentToday : 0;
        return s.dailyCap - spent;
    }
}
