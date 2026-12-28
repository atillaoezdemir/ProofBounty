import assert from "node:assert/strict";
import { it } from "node:test";
import { network } from "hardhat";
import { keccak256, parseEther, toHex } from "viem";
import PlatformModule from "../ignition/modules/Platform.js";
import LocalPlatformModule, { localBountyMetadata } from "../ignition/modules/LocalPlatform.js";

it("Ignition deploys all platform contracts and links their actual addresses", async () => {
  const connection = await network.create();
  try {
    const wallets = await connection.viem.getWalletClients();
    const deliverySigner = wallets[5].account.address;
    const { escrow, arbitration, keyRegistry, submissions } = await connection.ignition.deploy(PlatformModule, {
      parameters: { PlatformModule: { deliverySigner } },
    });
    const client = await connection.viem.getPublicClient();
    for (const contract of [escrow, arbitration, keyRegistry, submissions]) {
      const code = await client.getCode({ address: contract.address });
      assert.ok(code && code !== "0x");
    }
    assert.equal((await escrow.read.submissions()).toLowerCase(), submissions.address.toLowerCase());
    assert.equal((await arbitration.read.submissions()).toLowerCase(), submissions.address.toLowerCase());
    assert.equal((await submissions.read.escrow()).toLowerCase(), escrow.address.toLowerCase());
    assert.equal((await submissions.read.arbitration()).toLowerCase(), arbitration.address.toLowerCase());
    assert.equal((await submissions.read.deliverySigner()).toLowerCase(), deliverySigner.toLowerCase());
    // The reusable module does not silently choose economic inputs or create demo data.
    assert.equal(await arbitration.read.configured(), false);
    assert.equal(await arbitration.read.getJurorCount(), 0n);
  } finally {
    await connection.close();
  }
});

it("local Ignition fixture preserves the configured 30-juror preview and seeded bounty", async () => {
  const connection = await network.create("hardhatMainnet");
  try {
    const wallets = await connection.viem.getWalletClients();
    const { escrow, arbitration, keyRegistry, randomness } = await connection.ignition.deploy(LocalPlatformModule, {
      parameters: { PlatformModule: { deliverySigner: wallets[2].account.address } },
    });
    assert.equal(await arbitration.read.configured(), true);
    assert.equal((await arbitration.read.randomnessProvider()).toLowerCase(), randomness.address.toLowerCase());
    assert.equal((await arbitration.read.keyRegistry()).toLowerCase(), keyRegistry.address.toLowerCase());
    assert.equal(await arbitration.read.getJurorCount(), 30n);
    for (const wallet of wallets.slice(3, 33)) {
      const juror = await arbitration.read.getJuror([wallet.account.address]);
      assert.equal(juror.registered, true);
      assert.equal(juror.stake, parseEther("1"));
      assert.equal(await keyRegistry.read.keyOf([wallet.account.address]), "0x");
    }
    const bounty = await escrow.read.getBounty([1n]);
    assert.equal(bounty.open, true);
    assert.equal(bounty.company.toLowerCase(), wallets[0].account.address.toLowerCase());
    assert.equal(bounty.params.reward, parseEther("1"));
    assert.equal(bounty.params.scopeHash, keccak256(toHex(localBountyMetadata.scope)));
    assert.equal((await escrow.read.getBounty([2n])).open, false);
  } finally {
    await connection.close();
  }
});
