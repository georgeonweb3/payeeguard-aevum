// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

/// @title PayeeRegistry — Confirmation of Payee for Aevum
/// @notice Binds a human-readable payee name to exactly one address.
///         A payer approves a *name*; the vault later checks that the
///         invoice's payee address is the address registered for that name.
///         Lookalike names (edit distance 1 after normalisation) are flagged
///         so "Acme Ltd" vs "Acme Ltd." style tricks surface as warnings.
/// @dev Written for the QDay Aevum Builder Challenge #1 (Nov 16 – Dec 11, 2026).
///      QDay's ERC-8004 registry is not open for this challenge (per the
///      official starter kit), so the name→address mapping lives here.
contract PayeeRegistry {
    struct Payee {
        address account;
        bytes32 nameHash; // keccak256(normalised name)
        bool merchantSigned; // true if the payee itself signed the registration
        uint64 registeredAt;
    }

    /// @notice nameHash => payee record
    mapping(bytes32 => Payee) public payees;
    /// @notice account => nameHash (one primary name per account)
    mapping(address => bytes32) public nameOf;
    /// @notice normalised names kept for lookalike checks (bounded, demo-scale)
    bytes[] internal _names;

    event PayeeRegistered(bytes32 indexed nameHash, address indexed account, bool merchantSigned);
    event PayeeUpdated(bytes32 indexed nameHash, address indexed oldAccount, address indexed newAccount);

    error NameTaken(bytes32 nameHash);
    error AccountHasName(address account);
    error EmptyName();
    error NameTooLong();
    error NotPayeeOwner();
    error BadSignature();

    uint256 internal constant MAX_NAME = 64;

    /// @notice Normalise a name: lowercase, trim, collapse inner whitespace,
    ///         strip trailing punctuation. Deterministic and pure so the
    ///         front-end can mirror it exactly.
    function normalise(string memory name) public pure returns (bytes memory out) {
        bytes memory b = bytes(name);
        if (b.length == 0) revert EmptyName();
        if (b.length > MAX_NAME) revert NameTooLong();
        bytes memory tmp = new bytes(b.length);
        uint256 j = 0;
        bool lastSpace = true; // trims leading spaces too
        for (uint256 i = 0; i < b.length; i++) {
            uint8 c = uint8(b[i]);
            if (c >= 65 && c <= 90) c += 32; // A-Z -> a-z
            if (c == 32) {
                if (lastSpace) continue;
                lastSpace = true;
                tmp[j++] = bytes1(c);
            } else {
                lastSpace = false;
                tmp[j++] = bytes1(c);
            }
        }
        // trim trailing space + trailing punctuation (. , !)
        while (j > 0) {
            uint8 c = uint8(tmp[j - 1]);
            if (c == 32 || c == 46 || c == 44 || c == 33) j--;
            else break;
        }
        if (j == 0) revert EmptyName();
        out = new bytes(j);
        for (uint256 i = 0; i < j; i++) out[i] = tmp[i];
    }

    function nameHashOf(string memory name) public pure returns (bytes32) {
        return keccak256(normalise(name));
    }

    /// @notice Register your own name. merchantSigned = true (you are the payee).
    function register(string calldata name) external returns (bytes32 nh) {
        nh = nameHashOf(name);
        if (payees[nh].account != address(0)) revert NameTaken(nh);
        if (nameOf[msg.sender] != bytes32(0)) revert AccountHasName(msg.sender);
        payees[nh] = Payee(msg.sender, nh, true, uint64(block.timestamp));
        nameOf[msg.sender] = nh;
        _names.push(normalise(name));
        emit PayeeRegistered(nh, msg.sender, true);
    }

    /// @notice Register a name for a payee who signed an EIP-191 message
    ///         "PayeeGuard: I am <name>" — proves the payee claims the name.
    function registerWithSignature(string calldata name, address account, bytes calldata sig)
        external
        returns (bytes32 nh)
    {
        nh = nameHashOf(name);
        if (payees[nh].account != address(0)) revert NameTaken(nh);
        if (nameOf[account] != bytes32(0)) revert AccountHasName(account);
        bytes32 digest = keccak256(
            abi.encodePacked("\x19Ethereum Signed Message:\n32", keccak256(abi.encodePacked("PayeeGuard:", nh)))
        );
        if (_recover(digest, sig) != account) revert BadSignature();
        payees[nh] = Payee(account, nh, true, uint64(block.timestamp));
        nameOf[account] = nh;
        _names.push(normalise(name));
        emit PayeeRegistered(nh, account, true);
    }

    /// @notice The payee rotates their receiving address; the name follows.
    function updateAccount(address newAccount) external {
        bytes32 nh = nameOf[msg.sender];
        if (nh == bytes32(0)) revert NotPayeeOwner();
        if (nameOf[newAccount] != bytes32(0)) revert AccountHasName(newAccount);
        payees[nh].account = newAccount;
        nameOf[newAccount] = nh;
        delete nameOf[msg.sender];
        emit PayeeUpdated(nh, msg.sender, newAccount);
    }

    /// @notice Core Confirmation-of-Payee check used by the vault:
    ///         does `account` match the address registered for `name`?
    function confirm(string calldata name, address account) external view returns (bool) {
        return payees[nameHashOf(name)].account == account && account != address(0);
    }

    function accountFor(string calldata name) external view returns (address) {
        return payees[nameHashOf(name)].account;
    }

    /// @notice True if some *other* registered name is within edit distance 1
    ///         of this one — the UI must warn before the payer approves it.
    function hasLookalike(string calldata name) external view returns (bool) {
        bytes memory n = normalise(name);
        for (uint256 i = 0; i < _names.length; i++) {
            if (keccak256(_names[i]) == keccak256(n)) continue;
            if (_editDistanceAtMost1(n, _names[i])) return true;
        }
        return false;
    }

    function registeredCount() external view returns (uint256) {
        return _names.length;
    }

    function _editDistanceAtMost1(bytes memory a, bytes memory b) internal pure returns (bool) {
        uint256 la = a.length;
        uint256 lb = b.length;
        if (la > lb + 1 || lb > la + 1) return false;
        uint256 i = 0;
        uint256 j = 0;
        uint256 edits = 0;
        while (i < la && j < lb) {
            if (a[i] == b[j]) {
                i++;
                j++;
            } else {
                edits++;
                if (edits > 1) return false;
                if (la == lb) {
                    i++;
                    j++;
                } else if (la > lb) {
                    i++;
                } else {
                    j++;
                }
            }
        }
        if (i < la || j < lb) edits++;
        return edits <= 1;
    }

    function _recover(bytes32 digest, bytes calldata sig) internal pure returns (address) {
        if (sig.length != 65) revert BadSignature();
        bytes32 r;
        bytes32 s;
        uint8 v;
        assembly {
            r := calldataload(sig.offset)
            s := calldataload(add(sig.offset, 32))
            v := byte(0, calldataload(add(sig.offset, 64)))
        }
        if (v < 27) v += 27;
        address signer = ecrecover(digest, v, r, s);
        if (signer == address(0)) revert BadSignature();
        return signer;
    }
}
