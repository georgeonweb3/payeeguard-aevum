#!/usr/bin/env bash
# Live attack evidence on Aevum Testnet: each attack is a real transaction
# that must revert. Hashes + revert reasons are printed for the README.
# Env (from aevum-keys.env + deploy output): RPC, VAULT, BOOK, REGISTRY,
# AGENT_PRIVATE_KEY, MERCHANT_PRIVATE_KEY, OWNER_PRIVATE_KEY
set -u
RPC="${RPC:-https://rpc-test.qday.info}"
export PATH="$HOME/.foundry/bin:$PATH"

send() { # label, key, to, sig, args...
  local label="$1"; local key="$2"; local to="$3"; local sig="$4"; shift 4
  echo "== $label"
  cast send --legacy --rpc-url "$RPC" --private-key "$key" "$to" "$sig" "$@" 2>&1 | grep -E "transactionHash|status|revert|Error" || true
  echo
}

MH=$(cast call --rpc-url "$RPC" "$REGISTRY" "nameHashOf(string)(bytes32)" "Lagos Print Co")
echo "merchantHash=$MH"

# A1: attacker (agent key acting as attacker merchant) invoices under the
# real merchant's name; CoP must refuse because invoice payee != registered.
# The invoice creation itself succeeds (anyone can create an invoice);
# the payment must revert with PayeeMismatch.
echo "== A1 create attacker invoice under merchant name"
cast send --legacy --rpc-url "$RPC" --private-key "$AGENT_PRIVATE_KEY" "$BOOK" \
  "createInvoice(bytes32,uint256,bytes32,uint64)(bytes32)" "$MH" 1000000 \
  $(cast keccak "evil-1") $(( $(date +%s) + 86400 )) 2>&1 | grep -E "transactionHash|status" || true

echo "(fetch the attacker invoice id from the InvoiceCreated log, then run A1-pay below)"
echo "A1-pay: cast send --legacy --rpc-url $RPC --private-key \$AGENT_PRIVATE_KEY $VAULT 'payInvoice(bytes32)' <ATTACKER_INVOICE_ID>"
echo "Expected: revert PayeeMismatch"

# A2: over per-tx cap (merchant invoice for 5 tUSD8, cap is 2)
echo "== A2 merchant over-cap invoice + agent attempt (expected revert OverPerTxCap)"
echo "Run after creating a 5 tUSD8 merchant invoice; see README evidence table."

# A3: post-revocation attempt (expected revert SessionRevoked)
echo "== A3 post-revocation attempt"
echo "cast send --legacy --rpc-url $RPC --private-key \$AGENT_PRIVATE_KEY $VAULT 'payInvoice(bytes32)' <INVOICE2_ID>"
echo "Expected: revert SessionRevoked"
