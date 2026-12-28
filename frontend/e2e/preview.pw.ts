import { test, expect, type Page } from "@playwright/test";
import { createPublicClient, createWalletClient, getContract, http, parseEther, keccak256, toHex } from "viem";
import { hardhat } from "viem/chains";
import { keyDerivationMessage, deriveKeyPair } from "../src/messaging/keys";
const rpcUrl = process.env.BROWSER_RPC_URL ?? "http://127.0.0.1:8545";
const relayUrl = process.env.BROWSER_RELAY_URL ?? "http://127.0.0.1:8787";

async function testWallet(page: Page) {
  const response = await page.request.post(rpcUrl, { data: { jsonrpc: "2.0", id: 1, method: "eth_accounts", params: [] } });
  const { result: accounts } = await response.json();
  await page.addInitScript(({ rpcUrl, account }) => {
    // Test-only EIP-1193 bridge to unlocked LOCAL accounts. No wallet secret is embedded.
    const listeners = new Map<string, Set<(...args: unknown[]) => void>>();
    const provider = {
      isMetaMask: true, isConnected: () => true,
      on(event: string, handler: (...args: unknown[]) => void) { if (!listeners.has(event)) listeners.set(event, new Set()); listeners.get(event)!.add(handler); },
      removeListener(event: string, handler: (...args: unknown[]) => void) { listeners.get(event)?.delete(handler); },
      async request({ method, params = [] }: { method: string; params?: unknown[] }) {
        if (method === "eth_requestAccounts" || method === "eth_accounts") return [account];
        if (method === "wallet_switchEthereumChain" || method === "wallet_addEthereumChain") return null;
        const response = await fetch(rpcUrl, { method: "POST", headers: { "content-type": "application/json" },
          body: JSON.stringify({ jsonrpc: "2.0", id: 1, method, params }) });
        const data = await response.json();
        if (data.error) throw Object.assign(new Error(data.error.message), { code: data.error.code });
        return data.result;
      },
    };
    Object.defineProperty(window, "ethereum", { value: provider, configurable: true });
  }, { rpcUrl, account: accounts[0] });
  return accounts as `0x${string}`[];
}

async function connect(page: Page) {
  await page.goto("/");
  await expect(page.getByText("Local blockchain data", { exact: false })).toBeVisible();
  await page.getByRole("button", { name: "Connect wallet", exact: true }).click();
  await expect(page.getByRole("button", { name: "Disconnect", exact: true })).toBeVisible();
}

test("home reads a seeded bounty from the deployed chain without a wallet", async ({ page }) => {
  const failures: string[] = [];
  page.on("pageerror", (error) => failures.push(error.message));
  page.on("console", (message) => { if (message.type() === "error") failures.push(message.text()); });
  await page.goto("/");
  await expect(page.getByRole("heading", { name: "ProofBounty", exact: true })).toBeVisible();
  await expect(page.getByRole("heading", { name: "Local demo bounty", exact: true })).toBeVisible();
  await expect(page.getByText("Local blockchain data", { exact: false })).toBeVisible();
  await expect(page.locator(".network-up")).toContainText("block");
  expect(failures).toEqual([]);
});

test("wallet connects and create bounty sends a real transaction that survives reload", async ({ page }) => {
  await testWallet(page); await connect(page);
  await page.getByRole("button", { name: "Create bounty", exact: true }).click();
  const title = `Browser smoke bounty ${Date.now()}`;
  await page.getByLabel("Title", { exact: true }).fill(title);
  await page.getByLabel("Scope", { exact: true }).fill("Browser local demo scope");
  await page.getByLabel("Version of target 1").fill("browser-test-v1");
  await page.getByLabel("Reward (ETH)", { exact: true }).fill("0.25");
  await page.getByRole("button", { name: "Create bounty", exact: true }).click();
  await expect(page.getByText("was confirmed on the local blockchain", { exact: false })).toBeVisible();
  await expect(page.getByRole("heading", { name: title, exact: true })).toBeVisible();
  await page.reload();
  await expect(page.getByRole("heading", { name: title, exact: true })).toBeVisible();
  const manifest = await (await page.request.get("/runtime/deployment.json")).json();
  const client = createPublicClient({ chain: hardhat, transport: http(rpcUrl) });
  const escrow = getContract({ ...manifest.contracts.BountyEscrow, client });
  const logs = await client.getContractEvents({ ...manifest.contracts.BountyEscrow, eventName: "BountyCreated", fromBlock: BigInt(manifest.deploymentBlockNumber) });
  const last = logs.at(-1)! as unknown as { args: { bountyId: bigint } };
  const bounty = await escrow.read.getBounty([last.args.bountyId]) as { params: { reward: bigint } };
  expect(bounty.params.reward).toBe(parseEther("0.25"));
});

test("an old instance manifest disables writes rather than using stale addresses or mocks", async ({ page }) => {
  await testWallet(page);
  const manifest = await (await page.request.get("/runtime/deployment.json")).json();
  await page.route("**/runtime/deployment.json", (route) => route.fulfill({ json: { ...manifest, instanceId: "stale-instance" } }));
  await page.goto("/");
  await expect(page.getByRole("alert")).toContainText("local chain restarted");
  await page.getByRole("button", { name: "Connect wallet", exact: true }).click();
  await expect(page.getByRole("button", { name: "Create bounty", exact: true })).toBeDisabled();
  await expect(page.getByRole("heading", { name: "Local demo bounty", exact: true })).toHaveCount(0);
});

test("messaging publishes keys and sends signed encrypted data through the real relay", async ({ page }) => {
  const accounts = await testWallet(page);
  const manifest = await (await page.request.get("/runtime/deployment.json")).json();
  const peer = createWalletClient({ chain: hardhat, account: accounts[1], transport: http(rpcUrl) });
  const signature = await peer.signMessage({ message: keyDerivationMessage(accounts[1]) });
  const publicKey = deriveKeyPair(signature).publicKey;
  const registry = getContract({ ...manifest.contracts.KeyRegistry, client: peer });
  await registry.write.setKey([publicKey]);
  await connect(page);
  await page.getByRole("button", { name: "Create messaging key", exact: true }).click();
  await expect(page.getByLabel("Conversation with (address)")).toBeVisible();
  await page.getByLabel("Conversation with (address)").fill(accounts[1]);
  const plaintext = `Encrypted browser smoke message ${Date.now()}`;
  await page.getByLabel("Message", { exact: true }).fill(plaintext);
  await page.getByRole("button", { name: "Send", exact: true }).click();
  await expect(page.getByText(plaintext, { exact: true })).toBeVisible();
  await expect(page.getByText("message verified:", { exact: false })).toBeVisible();
  // The relay stores ciphertext, not the displayed plaintext.
  const hashElement = page.locator(".thread-hash code");
  await expect(hashElement).toBeVisible();
  const thread = `local:${keccak256(toHex([manifest.instanceId, ...[accounts[0], accounts[1]].map((a) => a.toLowerCase()).sort()].join(":")))}`;
  const stored = await (await page.request.get(`${relayUrl}/threads/${thread}/messages`)).json();
  expect(JSON.stringify(stored)).not.toContain(plaintext);
  expect(stored.at(-1).ciphertext).toMatch(/^0x[0-9a-f]+$/);
  expect(stored.at(-1).signature).toMatch(/^0x[0-9a-f]+$/);
});
