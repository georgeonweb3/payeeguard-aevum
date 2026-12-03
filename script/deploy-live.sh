#!/usr/bin/env bash
# PayeeGuard live deploy + evidence run. Run AFTER the Discord faucet
# claim lands (OWNER needs >=0.1 tQDAY and 5 tUSD8).
#   bash script/deploy-live.sh
# Steps: deploy -> LiveFlow -> live attacks (real reverting txs) ->
# fill config/README evidence -> commit + push. Prints every tx hash.
set -u
export PATH="$HOME/.foundry/bin:$PATH"
cd "$(dirname "$0")/.."
RPC="${RPC:-https://rpc-test.qday.info}"
set -a; . ~/workspace/goals/qday-aevum-builder-challenge-entry/hidden_files/aevum-keys.env; set +a
LOG=~/workspace/goals/qday-aevum-builder-challenge-entry/hidden_files/deploy-live.log
exec > >(tee -a "$LOG") 2>&1
echo "=== PayeeGuard live deploy $(date -u) ==="

retry() { for i in 1 2 3 4 5 6 7 8; do "$@" && return 0; echo "retry $i: $*"; sleep 10; done; return 1; }

echo "--- balances"
retry cast balance "$OWNER_ADDRESS" --rpc-url "$RPC"
retry cast call 0x456569838f1d43009A91ebA4263147Afd7233483 "balanceOf(address)(uint256)" "$OWNER_ADDRESS" --rpc-url "$RPC"

echo "--- deploy"
retry forge script script/Deploy.s.sol --rpc-url "$RPC" --broadcast --legacy
# parse addresses from broadcast file
python3 - <<'PY' > /tmp/pg-addrs.env
import json, glob
f = sorted(glob.glob("broadcast/Deploy.s.sol/44005/run-*.json"))[-1]
d = json.load(open(f))
creates = [t for t in d["transactions"] if t.get("transactionType") == "CREATE"]
names = ["REGISTRY", "BOOK", "VAULT"]
for n, t in zip(names, creates):
    print(f"{n}={t['contractAddress']}")
print(f"DEPLOY_BLOCK={d['receipts'][0]['blockNumber']}")
for t in d["transactions"]:
    print(f"# deploy tx {t.get('hash')}")
PY
cat /tmp/pg-addrs.env
set -a; . /tmp/pg-addrs.env; set +a
export REGISTRY BOOK VAULT

echo "--- live flow"
retry forge script script/LiveFlow.s.sol --rpc-url "$RPC" --broadcast --legacy

echo "--- live attacks (real reverting transactions)"
MH=$(retry cast call --rpc-url "$RPC" "$REGISTRY" "nameHashOf(string)(bytes32)" "Lagos Print Co")
echo "merchantHash=$MH"
# A1: agent (as attacker) creates invoice under merchant name, then tries to pay it
retry cast send --legacy --rpc-url "$RPC" --private-key "$AGENT_PRIVATE_KEY" "$BOOK" \
  "createInvoice(bytes32,uint256,bytes32,uint64)(bytes32)" "$MH" 1000000 \
  "$(cast keccak evil-1)" $(( $(date +%s) + 86400 ))
echo "A1 invoice created; fetch its id from the InvoiceCreated log on the explorer, then:"
echo "cast send --legacy --rpc-url $RPC --private-key \$AGENT_PRIVATE_KEY $VAULT 'payInvoice(bytes32)' <A1_ID>  # expect PayeeMismatch"
# A3: post-revocation attempt on invoice2 (id printed by LiveFlow above)
echo "A3: cast send --legacy --rpc-url $RPC --private-key \$AGENT_PRIVATE_KEY $VAULT 'payInvoice(bytes32)' <INVOICE2_ID>  # expect SessionRevoked"

echo "--- fill config + README"
AGENT="$AGENT_ADDRESS" DEMO_URL="https://georgeonweb3.github.io/payeeguard-aevum/" COMMIT="$(git rev-parse --short HEAD)" bash script/fill-config.sh
echo "NEXT: paste tx hashes into README EVIDENCE_TABLE_PLACEHOLDER + SUBMISSION.md, commit, push."
echo "=== done (manual evidence paste remains) ==="
