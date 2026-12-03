// PayeeGuard agent runner — the AI agent proposes, the contract decides.
//
// Usage:
//   AGENT_PRIVATE_KEY=0x... VAULT=0x... BOOK=0x... node agent.mjs <invoiceId>
//   AGENT_PRIVATE_KEY=0x... VAULT=0x... BOOK=0x... node agent.mjs <invoiceId> --compromised
//
// Normal mode: read the invoice, run the vault's on-chain pre-flight,
// explain the result in plain language, and pay only if pre-flight passes.
// The pre-flight is advisory UX only — the contract re-checks everything
// inside payInvoice, so a lying or compromised agent still cannot move
// money outside its mandate.
//
// --compromised simulates a prompt-injected / stolen-key agent: it skips
// pre-flight and fires payInvoice directly. On-chain, the vault refuses
// anything outside the session's caps, payee rules, and expiry. That is
// the point of the design: safety does not depend on the agent behaving.
import { createPublicClient, createWalletClient, http, defineChain } from "viem";
import { privateKeyToAccount } from "viem/accounts";

const RPC = process.env.RPC || "https://rpc-test.qday.info";
const VAULT = process.env.VAULT;
const BOOK = process.env.BOOK;
const KEY = process.env.AGENT_PRIVATE_KEY;
const invoiceId = process.argv[2];
const compromised = process.argv.includes("--compromised");

if (!VAULT || !BOOK || !KEY || !invoiceId) {
  console.error("Set VAULT, BOOK, AGENT_PRIVATE_KEY and pass an invoice id.");
  process.exit(2);
}

const aevum = defineChain({
  id: 44005,
  name: "QDay Aevum Testnet",
  nativeCurrency: { name: "tQDAY", symbol: "tQDAY", decimals: 18 },
  rpcUrls: { default: { http: [RPC] } },
  blockExplorers: { default: { name: "Aevum Explorer", url: "https://explorer-test.qday.info" } },
});

const vaultAbi = [
  { type: "function", name: "payInvoice", stateMutability: "nonpayable", inputs: [{ name: "invoiceId", type: "bytes32" }], outputs: [{ name: "newRoot", type: "bytes32" }] },
  { type: "function", name: "preflight", stateMutability: "view", inputs: [{ name: "agent", type: "address" }, { name: "invoiceId", type: "bytes32" }], outputs: [{ name: "ok", type: "bool" }, { name: "reason", type: "uint8" }] },
  { type: "function", name: "sessionRemaining", stateMutability: "view", inputs: [{ name: "agent", type: "address" }], outputs: [{ name: "", type: "uint256" }] },
];
const bookAbi = [
  { type: "function", name: "getInvoice", stateMutability: "view", inputs: [{ name: "invoiceId", type: "bytes32" }], outputs: [{ name: "", type: "tuple", components: [
    { name: "payee", type: "address" }, { name: "payeeNameHash", type: "bytes32" }, { name: "amount", type: "uint256" },
    { name: "memoHash", type: "bytes32" }, { name: "expiresAt", type: "uint64" }, { name: "status", type: "uint8" },
    { name: "payer", type: "address" }, { name: "paidAt", type: "uint64" } ] }] },
];

const REASONS = [
  "OK", "no session for this agent key", "session revoked by owner", "session expired",
  "invoice closed (paid/cancelled/expired)", "PAYEE MISMATCH — Confirmation of Payee block",
  "payee not approved for this session", "over per-transaction cap", "over daily cap",
  "insufficient vault balance",
];

const account = privateKeyToAccount(KEY);
const pub = createPublicClient({ chain: aevum, transport: http(RPC) });
const wallet = createWalletClient({ account, chain: aevum, transport: http(RPC) });

const inv = await pub.readContract({ address: BOOK, abi: bookAbi, functionName: "getInvoice", args: [invoiceId] });
console.log(`Invoice ${invoiceId}`);
console.log(`  payee:  ${inv.payee}`);
console.log(`  amount: ${Number(inv.amount) / 1e6} tUSD8`);
console.log(`  status: ${["Open", "Paid", "Cancelled"][inv.status]}`);

if (!compromised) {
  const [ok, reason] = await pub.readContract({ address: VAULT, abi: vaultAbi, functionName: "preflight", args: [account.address, invoiceId] });
  console.log(`Pre-flight: ${ok ? "PASS" : "BLOCKED"} — ${REASONS[reason]}`);
  if (!ok) { console.log("Agent stands down. No transaction sent."); process.exit(0); }
} else {
  console.log("COMPROMISED MODE: skipping pre-flight, firing payInvoice directly…");
}

try {
  const hash = await wallet.writeContract({ address: VAULT, abi: vaultAbi, functionName: "payInvoice", args: [invoiceId], type: "legacy" });
  console.log(`payInvoice tx: ${hash}`);
  const receipt = await pub.waitForTransactionReceipt({ hash });
  console.log(`status: ${receipt.status} · explorer: https://explorer-test.qday.info/tx/${hash}`);
} catch (e) {
  console.log(`payInvoice reverted on-chain: ${e.shortMessage || e.message}`);
  console.log("The vault refused. Attacker take: 0 tUSD8.");
}
const remaining = await pub.readContract({ address: VAULT, abi: vaultAbi, functionName: "sessionRemaining", args: [account.address] });
console.log(`Session daily allowance remaining: ${Number(remaining) / 1e6} tUSD8`);
