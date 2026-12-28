import assert from "node:assert/strict";
import { it } from "node:test";
import { parseEther } from "viem";
import { runArbitrationDemo } from "../scripts/lib/arbitrationDemo.js";

it("real contracts deploy within EIP-170 and complete a Level 1 dispute and reward claim", async () => {
  const result = await runArbitrationDemo();
  assert.ok(result.runtimeBytes <= 24_576);
  assert.equal(result.earlyReward, 0n);
  assert.equal(result.reward, parseEther("1"));
  assert.equal(result.remainingReward, 0n);
  assert.equal(result.status, 6); // ISubmissions.Status.Paid
});
