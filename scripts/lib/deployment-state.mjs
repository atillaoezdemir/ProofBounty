import { createHash } from "node:crypto";
import { readFile } from "node:fs/promises";
export const contractArtifacts = {
  Arbitration: "artifacts/contracts/Arbitration.sol/Arbitration.json",
  BountyEscrow: "artifacts/contracts/BountyEscrow.sol/BountyEscrow.json",
  KeyRegistry: "artifacts/contracts/KeyRegistry.sol/KeyRegistry.json",
  Submissions: "artifacts/contracts/Submissions.sol/Submissions.json",
  MockRandomnessProvider: "artifacts/contracts/test/MockRandomnessProvider.sol/MockRandomnessProvider.json",
};
export async function buildFingerprint() {
  const hash = createHash("sha256");
  for (const path of Object.values(contractArtifacts)) {
    const artifact = JSON.parse(await readFile(path, "utf8"));
    hash.update(JSON.stringify([artifact.abi, artifact.bytecode]));
  }
  return hash.digest("hex");
}
