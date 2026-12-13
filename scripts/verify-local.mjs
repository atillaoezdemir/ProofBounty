import { createPublicClient, getContract, http, keccak256 } from "viem";
import { hardhat } from "viem/chains";
const frontend = process.env.FRONTEND_URL ?? `http://127.0.0.1:${process.env.FRONTEND_PORT ?? 3000}`;
const rpc = process.env.BROWSER_RPC_URL ?? `http://127.0.0.1:${process.env.RPC_PORT ?? 8545}`;
const relay = process.env.BROWSER_RELAY_URL ?? `http://127.0.0.1:${process.env.RELAY_PORT ?? 8787}`;
async function verify() {
const home = await fetch(frontend);
if (!home.ok || !(await home.text()).includes('id="root"')) throw new Error("Frontend HTTP check failed.");
const manifest = await (await fetch(`${frontend}/runtime/deployment.json`, { cache: "no-store" })).json();
const metaResponse = await fetch(rpc, { method: "POST", headers: { "content-type": "application/json" },
  body: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "hardhat_metadata", params: [] }) });
const metadata = (await metaResponse.json()).result;
if (manifest.schemaVersion !== 1 || metadata.chainId !== 31337 || metadata.instanceId !== manifest.instanceId) throw new Error("Stale or nonlocal deployment.");
const client = createPublicClient({ chain: hardhat, transport: http(rpc) });
for (const [name, contract] of Object.entries(manifest.contracts)) {
  const code = await client.getCode({ address: contract.address });
  if (!code || code === "0x" || keccak256(code) !== contract.codeHash) throw new Error(`Contract verification failed: ${name}`);
}
const escrow = getContract({ ...manifest.contracts.BountyEscrow, client });
const arbitration = getContract({ ...manifest.contracts.Arbitration, client });
const bounty = await escrow.read.getBounty([1n]);
if (!bounty.open || bounty.params.reward !== 10n ** 18n) throw new Error("Seeded bounty is missing.");
if ((await escrow.read.submissions()).toLowerCase() !== manifest.contracts.Submissions.address.toLowerCase()) throw new Error("Escrow link mismatch.");
if ((await arbitration.read.submissions()).toLowerCase() !== manifest.contracts.Submissions.address.toLowerCase()) throw new Error("Arbitration link mismatch.");
const registered = await arbitration.read.getJurorCount();
if (registered < 30n) throw new Error("Expected 30 seeded jurors; start node with --network hardhatMainnet.");
const relayResponse = await fetch(`${relay}/threads/health/messages`);
if (!relayResponse.ok) throw new Error("Relay HTTP check failed.");
console.log(JSON.stringify({ frontend, rpc, relay, chainId: 31337, instanceId: manifest.instanceId,
  contractsVerified: Object.keys(manifest.contracts).length, seededBountyId: "1",
  registeredJurors: (await arbitration.read.getJurorCount()).toString() }, null, 2));

}
let failure;
for (let attempt = 0; attempt < 30; attempt++) {
  try { await verify(); failure = undefined; break; }
  catch (error) { failure = error; await new Promise((resolve) => setTimeout(resolve, 1000)); }
}
if (failure) throw new Error(`Local verification failed: ${failure.message}. Check Compose health and configured ports.`);
