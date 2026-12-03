# DoraHacks BUIDL submission text — PayeeGuard

Paste-ready for dorahacks.io/hackathon/qday. Fill the bracketed links at deploy time.

## Project name
PayeeGuard — agent payments that cannot pay the wrong person

## One-line hook
A compromised AI agent key tried eight ways to steal from this vault. It got 0 tUSD8.

## Description (hook + worked example + proof first)

An AI agent with a compromised key tried eight ways to steal from this vault and got **0 tUSD8**; the same key holding funds directly drained 500/500. PayeeGuard is a tUSD8 payment flow on Aevum Testnet where Confirmation of Payee, spend caps, and session expiry are enforced by the contract itself. The agent only proposes an invoice id; deterministic code decides.

Worked example: Lagos Print Co issues invoice #1001 for 1.5 tUSD8. The payer's agent, capped at 2 tUSD8 per payment and 3 per day, pays it in one transaction and the receipt extends a hash chain anyone can recompute. Then the attacks: an invoice dressed in the merchant's name but pointing at the attacker's address reverts with PayeeMismatch; a 5 tUSD8 invoice reverts with OverPerTxCap; after the owner revokes the session, the next attempt reverts with SessionRevoked. Every step is a real Aevum transaction (links below).

Proof: adversary eval 8/8 attack classes blocked, attacker take 0 (reproduce: `forge test --match-contract AdversaryEval -vv`); 23/23 tests green; contracts live on Aevum (44005) with live payment and live attack-revert transactions on the explorer.

## Tracks
Confirmation of Payee · Native AI Assistants · Invoice Payments

## Links
- GitHub repo: [REPO_URL]
- Live demo (no login needed): [DEMO_URL]
- Contracts: PayeeRegistry [REGISTRY] · InvoiceBook [BOOK] · AgentVault [VAULT] · tUSD8 `0x456569838f1d43009A91ebA4263147Afd7233483`
- Evidence transactions: [TX_LIST]

## Problem
Stablecoin payments by AI agents are coming, but an agent key is a bearer instrument: prompt-inject the agent or steal its key and the money walks. Today's agent wallets ask the model to behave. PayeeGuard assumes the agent is compromised and makes the contract the safety boundary: payee identity is confirmed against a registry before money moves, every session carries hard caps and an expiry, and revocation is instant.

## Architecture
- **PayeeRegistry** — binds a normalised payee name to exactly one address; punctuation/case tricks collapse to the same name, edit-distance-1 lookalikes are flagged, payees can register by signature and rotate addresses.
- **InvoiceBook** — merchants create exact-amount invoices with a fixed payee and expiry; an invoice can be paid once, only for its exact amount (closing the starter-kit Checkout hole where anyone can pay any order with any amount).
- **AgentVault** — payer-funded vault issuing agent sessions (per-tx cap, daily cap, expiry, approved-payee set). `payInvoice` checks session liveness, invoice state, Confirmation of Payee, payee approval, caps, and balance — in that order — and reverts with a named error on any failure. Receipts extend a hash chain for a tamper-evident audit trail. A read-only `preflight` mirrors the checks for plain-language UX.
- **Agent runner** (viem) — proposes payments, with a `--compromised` mode that skips pre-flight to prove the contract still refuses.
- **Demo UI** — read-only proof viewer: live vault state, invoice pre-flight checker, attack table, chunked receipt reader (respects Aevum's 1,000-block log limit).

## Core workflows
1. Merchant registers a payee name → issues an invoice.
2. Payer funds the vault → opens a capped agent session for approved payees.
3. Agent pays the invoice → merchant receives exact tUSD8 → receipt hash extends.
4. Attack or mistake → contract reverts with a plain-language reason; 0 moves.
5. Owner revokes → agent is powerless from the next block.

## Technologies
Solidity 0.8.26 (Shanghai), Foundry, tUSD8 (ERC-20, 6 decimals) on Aevum Testnet 44005, viem agent runner, static demo + Docker. Aevum quirks handled: legacy transactions, HTTPS polling, 1,000-block log chunking.

## What is real / known weakness
All contracts, payments, and attack reverts are real Aevum testnet transactions. Live demo amounts are faucet-sized (the Discord faucet grants 5 tUSD8); the full 8-attack eval at 500 tUSD8 scale runs in the test suite with the same code paths. Payee names are self-registered and can be squatted; mitigations shipped are normalisation, lookalike warnings, and owner-approved payee sets, with QDay's ERC-8004 registry as the mainnet identity upgrade once QDay opens it.

## Roadmap
ERC-8004-backed payee verification · ERC-4337 session keys via QDay smart accounts · x402 invoice delivery so APIs can bill agents through the same guarded flow · merchant dashboard with dispute windows.

## Team
George Agbe (solo) — freelance Web3 developer, Lagos, Nigeria. GitHub: georgeonweb3.
