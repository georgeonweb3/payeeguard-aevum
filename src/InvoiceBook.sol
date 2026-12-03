// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

/// @title InvoiceBook — merchant-created, exact-amount invoices
/// @notice The merchant (payee) creates the invoice, so the amount and the
///         receiving address are fixed by the party being paid — never by
///         the payer or the payer's agent. This closes the starter-kit
///         Checkout hole ("anyone can pay any order, with any amount"):
///         an invoice can be paid once, for its exact amount, before expiry,
///         and only to its own payee.
contract InvoiceBook {
    enum Status {
        Open,
        Paid,
        Cancelled
    }

    struct Invoice {
        address payee; // merchant receiving address (must match registry name)
        bytes32 payeeNameHash; // name the payer will confirm against
        uint256 amount; // exact tUSD8 amount, 6 decimals
        bytes32 memoHash; // hash of off-chain memo (order details)
        uint64 expiresAt;
        Status status;
        address payer; // set on payment
        uint64 paidAt;
    }

    mapping(bytes32 => Invoice) public invoices;
    mapping(address => uint256) public nonces; // per-merchant invoice counter
    address public vault; // only the AgentVault may mark invoices paid
    address public immutable deployer;

    constructor() {
        deployer = msg.sender;
    }

    function setVault(address v) external {
        require(msg.sender == deployer && vault == address(0), "vault locked");
        vault = v;
    }

    event InvoiceCreated(
        bytes32 indexed invoiceId, address indexed payee, bytes32 payeeNameHash, uint256 amount, uint64 expiresAt
    );
    event InvoicePaid(bytes32 indexed invoiceId, address indexed payer, address indexed payee, uint256 amount);
    event InvoiceCancelled(bytes32 indexed invoiceId);

    error ZeroAmount();
    error BadExpiry();
    error InvoiceNotOpen(bytes32 invoiceId);
    error InvoiceExpired(bytes32 invoiceId);
    error NotInvoicePayee();

    /// @notice Merchant creates an invoice. `payeeNameHash` is the registry
    ///         name hash the payer will confirm (PayeeRegistry.nameHashOf).
    function createInvoice(bytes32 payeeNameHash, uint256 amount, bytes32 memoHash, uint64 expiresAt)
        external
        returns (bytes32 invoiceId)
    {
        if (amount == 0) revert ZeroAmount();
        if (expiresAt <= block.timestamp) revert BadExpiry();
        uint256 n = nonces[msg.sender]++;
        invoiceId = keccak256(abi.encode(msg.sender, n, payeeNameHash, amount, memoHash));
        invoices[invoiceId] = Invoice({
            payee: msg.sender,
            payeeNameHash: payeeNameHash,
            amount: amount,
            memoHash: memoHash,
            expiresAt: expiresAt,
            status: Status.Open,
            payer: address(0),
            paidAt: 0
        });
        emit InvoiceCreated(invoiceId, msg.sender, payeeNameHash, amount, expiresAt);
    }

    function cancelInvoice(bytes32 invoiceId) external {
        Invoice storage inv = invoices[invoiceId];
        if (inv.payee != msg.sender) revert NotInvoicePayee();
        if (inv.status != Status.Open) revert InvoiceNotOpen(invoiceId);
        inv.status = Status.Cancelled;
        emit InvoiceCancelled(invoiceId);
    }

    /// @notice Called by AgentVault after every safety check passed.
    ///         Marks the invoice paid exactly once.
    function markPaid(bytes32 invoiceId, address payer) external {
        require(msg.sender == vault, "only vault");
        Invoice storage inv = invoices[invoiceId];
        if (inv.status != Status.Open) revert InvoiceNotOpen(invoiceId);
        if (block.timestamp > inv.expiresAt) revert InvoiceExpired(invoiceId);
        inv.status = Status.Paid;
        inv.payer = payer;
        inv.paidAt = uint64(block.timestamp);
        emit InvoicePaid(invoiceId, payer, inv.payee, inv.amount);
    }

    function getInvoice(bytes32 invoiceId) external view returns (Invoice memory) {
        return invoices[invoiceId];
    }

    function isOpen(bytes32 invoiceId) external view returns (bool) {
        Invoice storage inv = invoices[invoiceId];
        return inv.status == Status.Open && block.timestamp <= inv.expiresAt;
    }
}
