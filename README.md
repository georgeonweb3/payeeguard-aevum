# PayeeGuard — agent payments that cannot pay the wrong person

**Live demo:** DEMO_URL_PLACEHOLDER · **Aevum Testnet (chain 44005)** · Built solo by George Agbe for the QDay Aevum Builder Challenge #1 (tracks: Confirmation of Payee, Native AI Assistants, Invoice Payments).

> A compromised AI agent key tried eight ways to steal from this vault. It got **0 tUSD8**. The same key holding funds directly drained **500/500**. Confirmation of Payee, spend caps, and session expiry are enforced by the contract itself — the agent only proposes, deterministic code decides.

## The worked example (60 seconds)

Lagos Print Co finishes a print job and issues invoice #1001 for **1.5 tUSD8**. George's agent, holding a session key capped at 2 tUSD8 per payment and 3 tUSD8 per day, pays it in one transaction; the receipt extends a hash chain anyone can recompute. Then the attack reel: an invoice dressed in the merchant's name but pointing at the attacker's address reverts with `PayeeMismatch`; a 5 tUSD8 invoice reverts with `OverPerTxCap`; after George revokes the session, the next attempt reverts with `SessionRevoked`. Every step is a real Aevum transaction, linked in the evidence table below.

## Quantified proof

- **Adversary eval:** 8 attack classes, **8/8 blocked, attacker take 0 tUSD8**; unguarded baseline loses 500/500. Reproduce: `forge test --match-contract AdversaryEval -vv`.
- **Test suite:** 24/24 green (`forge test`) — happy path, caps, daily reset, revocation, replay, expiry, CoP, lookalike names, receipt-chain recomputation.
- **On-chain:** deployment + live payment/attack evidence land via `script/deploy-live.sh` (see evidence table below; filled at deploy time).

## How it works

```
Merchant ──register(name)──▶ PayeeRegistry   (name → one address, lookalikes flagged)
Merchant ──createInvoice───▶ InvoiceBook     (exact amount, payee fixed, expiry)
Payer ──fund + session─────▶ AgentVault      (per-tx cap, daily cap, expiry, approved payees)
Agent ──payInvoice(id)─────▶ AgentVault      (proposes only)
                               │ checks, in order:
                               │  session live? invoice open? CoP match?
                               │  payee approved? caps? balance?
                               ├─ any failure → revert (named error, 0 moved)
                               └─ pass → tUSD8 to merchant + receipt hash extends
```

**Who owns the safety decision:** the `AgentVault` contract. The agent (script or LLM) supplies only an invoice id. Named refusal paths: `SessionRevoked`, `SessionExpired`, `PayeeMismatch`, `PayeeNotApproved`, `OverPerTxCap`, `OverDailyCap`, `InvoiceClosed`, `InsufficientVaultBalance`. The owner revokes a session in one transaction; the next attempt reverts.

**Why this is not the starter-kit Checkout:** the official kit warns its Checkout lets anyone pay any order with any amount (`pay(orderId, 1)` front-runs the real buyer). PayeeGuard invoices are merchant-created with exact amounts and a fixed payee, and payment additionally requires the payee address to match the registered name — closing that hole by construction.

## Contracts (Aevum Testnet, chain 44005)

| Contract | Address |
|---|---|
| PayeeRegistry | REGISTRY_PLACEHOLDER |
| InvoiceBook | BOOK_PLACEHOLDER |
| AgentVault | VAULT_PLACEHOLDER |
| tUSD8 (official) | `0x456569838f1d43009A91ebA4263147Afd7233483` |

Explorer: https://explorer-test.qday.info · RPC: https://rpc-test.qday.info · Deployed from commit COMMIT_PLACEHOLDER. (Explorer source verification is not yet available on Aevum per the official starter kit; addresses + exact commit are given instead, as the kit instructs.)

## Evidence (live testnet transactions)

EVIDENCE_TABLE_PLACEHOLDER

## Run it yourself

Prereqs: Foundry, Node 22+.

```bash
# 1. Contracts + full test suite (local, no funds needed)
forge test -vv
forge test --match-contract AdversaryEval -vv   # the attack reel

# 2. Deploy to Aevum (fund the deployer from the QDay Discord faucet first)
OWNER_PRIVATE_KEY=0x... forge script script/Deploy.s.sol --rpc-url https://rpc-test.qday.info --broadcast --legacy

# 3. Run the live flow (register payee, fund vault, agent pays, revoke)
#    env: OWNER_PRIVATE_KEY AGENT_PRIVATE_KEY MERCHANT_PRIVATE_KEY REGISTRY BOOK VAULT
forge script script/LiveFlow.s.sol --rpc-url https://rpc-test.qday.info --broadcast --legacy

# 4. Agent runner (normal + compromised modes)
cd agent && npm install
AGENT_PRIVATE_KEY=0x... VAULT=0x... BOOK=0x... node agent.mjs <invoiceId>
AGENT_PRIVATE_KEY=0x... VAULT=0x... BOOK=0x... node agent.mjs <invoiceId> --compromised

# 5. Demo UI (read-only proof viewer + pre-flight checker)
docker build -t payeeguard . && docker run -p 8080:8080 payeeguard
# or: cd docs && python3 -m http.server 8080
```

Chain quirks handled: Shanghai EVM (`evm_version = "shanghai"`), legacy (type-0) transactions, HTTPS polling (no WebSocket RPC), 1,000-block `eth_getLogs` chunking in the demo's receipt reader.

## What is real and what is not

| Layer | Real? | Notes |
|---|---|---|
| Chain | Real Aevum Testnet (44005) | Contracts, payments, and attack reverts go on-chain via the deploy runbook; tx hashes in the evidence table |
| Money | Test tokens only | tUSD8 from the official faucet (5 tUSD8); live demo amounts are small (1–2 tUSD8) because the faucet grants 5 |
| Payee identity | Self-registered names | A payee claims a name by registering it (or by signature). Names can be squatted before the real merchant registers — see weakness below |
| Agent | Scripted runner | `agent/agent.mjs` is a deterministic runner with a `--compromised` mode; no LLM is in the loop on testnet. The contract does not care: it refuses out-of-mandate proposals from any caller |
| Caps at scale | Proven in tests at 500 tUSD8 scale | The adversary eval runs the full 8-attack suite locally at 500 tUSD8; the live testnet run uses faucet-sized amounts with the same code paths |
| Approvals | Owner-signed sessions | Session creation/revocation are owner transactions; there is no admin backdoor and no upgrade proxy |

**Named weakness:** payee names are first-come-first-served, so an attacker could squat a merchant's name before the merchant registers, then pass CoP for invoices the attacker issues under that name. Mitigations shipped: normalisation kills punctuation/case tricks, edit-distance-1 lookalikes are flagged for payer warning, and sessions can restrict to owner-approved payees only (the demo session does). The mainnet path is QDay's ERC-8004 identity registry once QDay opens it (it is in internal testing during this challenge, per the starter kit), which turns self-attested names into verified identities without changing the vault's check.

## Roadmap to mainnet

1. ERC-8004-backed payee verification when QDay opens the registry.
2. ERC-4337 session keys via QDay smart accounts (agent wallets are live on Aevum testnet) so the session lives in the account itself.
3. x402 invoice delivery: the invoice id becomes the HTTP 402 payment reference, so APIs can bill agents through the same guarded flow.
4. Merchant dashboard + dispute window (payee-signed delivery receipts before release for high-value invoices).

## Dependencies and credit

- Foundry + forge-std (MIT/Apache-2.0) for contracts and tests.
- viem (MIT) for the agent runner.
- Chain parameters, tUSD8 address, and Aevum quirks from the official QDay starter kit (MIT, github.com/qday-io/aevum-starter-kit) — used as reference documentation; all PayeeGuard contracts are original code written during the Nov 16 – Dec 11 build window.
- License: MIT (see LICENSE).
