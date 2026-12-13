import { readFile, mkdir, writeFile, rename } from "node:fs/promises";
import { spawn } from "node:child_process";
import { setTimeout } from "node:timers/promises";
import { buildFingerprint } from "../scripts/lib/deployment-state.mjs";
const buildId = await buildFingerprint();
const rpcUrl = process.env.LOCAL_RPC_URL ?? "http://127.0.0.1:8545";
const output = process.env.DEPLOYMENT_DIR ?? "frontend/public/runtime";
let stopping = false;
process.on("SIGTERM", () => { stopping = true; });
process.on("SIGINT", () => { stopping = true; });
let child;
function deploy() {
  return new Promise((resolve) => {
    child = spawn("npx", ["hardhat", "run", "scripts/deploy-local.ts", "--network", "localhost", "--no-compile"], { stdio: "inherit", env: process.env });
    child.once("exit", (code) => resolve(code === 0));
    child.once("error", (error) => { console.error(error.message); resolve(false); });
  });
}
while (!stopping) {
  try {
    const response = await fetch(rpcUrl, { method: "POST", headers: { "content-type": "application/json" },
      body: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "hardhat_metadata", params: [] }), signal: AbortSignal.timeout(3000) });
    const data = await response.json();
    if (!data.result?.instanceId || data.result.chainId !== 31337) throw new Error("Expected a local Hardhat chain 31337.");
    let manifest;
    try { manifest = JSON.parse(await readFile(`${output}/deployment.json`, "utf8")); } catch {}
    if (manifest?.instanceId !== data.result.instanceId || manifest?.buildId !== buildId) {
      console.log("Fresh local chain detected: deploying and seeding contracts.");
      await mkdir(output, { recursive: true });
      await writeFile(`${output}/deployment.json.pending`, JSON.stringify({ status: "deploying" }));
      await rename(`${output}/deployment.json.pending`, `${output}/deployment.json`);
      await deploy();
    }
  } catch (error) { console.error(`Deployment watcher: ${error.message}`); }
  await setTimeout(2000);
}
if (child && child.exitCode === null) child.kill("SIGTERM");
