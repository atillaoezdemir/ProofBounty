import { readFile } from "node:fs/promises";
const url = process.env.LOCAL_RPC_URL ?? "http://127.0.0.1:8545";
try {
  const response = await fetch(url, { method: "POST", headers: { "content-type": "application/json" },
    body: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "hardhat_metadata", params: [] }), signal: AbortSignal.timeout(2000) });
  const data = await response.json();
  if (!response.ok || !data.result?.instanceId || data.result.chainId !== 31337) process.exit(1);
  if (process.argv[2] === "deployment") {
    const manifest = JSON.parse(await readFile(`${process.env.DEPLOYMENT_DIR ?? "/shared"}/deployment.json`, "utf8"));
    if (manifest.schemaVersion !== 1 || manifest.instanceId !== data.result.instanceId) process.exit(1);
  }
} catch { process.exit(1); }
