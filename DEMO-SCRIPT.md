# Demo script (3–5 min live, Demo Day Dec 15, 07:00 WAT if top 5; also the recorded walkthrough)

0:00 Hook (15s): "An AI agent with a compromised key tried eight ways to steal from this vault. It got zero. This is PayeeGuard, on Aevum."
0:15 Problem (30s): Agent keys are bearer instruments. Prompt injection or a stolen key = money walks. Most agent wallets ask the model to behave. We assume it won't.
0:45 Live flow (90s): Merchant registers "Lagos Print Co" (show registry). Invoice #1001 for 1.5 tUSD8. Agent pays inside its 2/3 caps (show tx on explorer, merchant balance moves, receipt root extends).
2:15 Attack reel (90s): Attacker invoice in the merchant's name -> PayeeMismatch revert on screen. 5 tUSD8 invoice -> OverPerTxCap. Revoke session -> SessionRevoked. Attacker balance: 0. Unguarded baseline drains 500 (test output on screen).
3:45 Why Aevum (30s): tUSD8 settlement on 44005, ERC-8004 identity upgrade path, ERC-4337 session keys next, x402 invoice delivery.
4:15 Close (15s): "The agent proposes. The contract decides. Repo, tests, and every transaction are public — check them."
