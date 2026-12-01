import type { Hex } from "viem";
import { privateKeyToAccount } from "viem/accounts";
import { beforeAll, describe, expect, it } from "vitest";
import { decrypt } from "./encryption";
import { type KeyPair, deriveKeyPair, keyDerivationMessage } from "./keys";
import { type Message, composeMessage, hashMessage, verifyThread } from "./thread";

const CHAIN_ID = 31337;
const THREAD = "submission-7";
const alice = privateKeyToAccount("0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80");
const bob = privateKeyToAccount("0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d");
const eve = privateKeyToAccount("0x5de4111afa1a4b94908f83103eb1f1706367c2e68ca870fc3fb9a804cdab365a");
type Account = typeof alice;

const options = { chainId: CHAIN_ID, thread: THREAD, participants: [alice.address, bob.address] as [Hex, Hex] };
const keys = new Map<Account, KeyPair>();
let thread: Message[];

async function send(from: Account, to: Account, plaintext: string, messages: Message[]) {
  return composeMessage({
    chainId: CHAIN_ID,
    thread: THREAD,
    previous: messages.at(-1),
    from: from.address,
    to: to.address,
    plaintext,
    privateKey: keys.get(from)!.privateKey,
    peerPublicKey: keys.get(to)!.publicKey,
    sign: (data) => from.signTypedData(data),
  });
}

beforeAll(async () => {
  for (const account of [alice, bob, eve]) {
    const signature = await account.signMessage({ message: keyDerivationMessage(account.address) });
    keys.set(account, deriveKeyPair(signature));
  }
  thread = [];
  thread.push(await send(alice, bob, "Report: SQL injection in /login", thread));
  thread.push(await send(bob, alice, "Received, we are reproducing it.", thread));
  thread.push(await send(alice, bob, "PoC attached: curl ...", thread));
});

describe("a thread", () => {
  it("is valid when unchanged", async () => {
    expect(await verifyThread(thread, options)).toEqual({ ok: true });
  });

  it("links each message to the previous one", () => {
    expect(thread.map((message) => message.index)).toEqual([0n, 1n, 2n]);
    expect(thread[1].prevHash).toBe(thread[0].hash);
    expect(thread[2].prevHash).toBe(thread[1].hash);
  });

  it("can be read by both participants", () => {
    const [first, second] = thread;
    expect(decrypt(first, keys.get(bob)!.privateKey, keys.get(alice)!.publicKey, THREAD)).toBe(
      "Report: SQL injection in /login",
    );
    expect(decrypt(second, keys.get(bob)!.privateKey, keys.get(alice)!.publicKey, THREAD)).toBe(
      "Received, we are reproducing it.",
    );
  });

  it("accepts an anchored hash that is part of it", async () => {
    expect(await verifyThread(thread, { ...options, anchoredHash: thread[1].hash })).toEqual({ ok: true });
  });
});

describe("tampered messages", () => {
  it("are found when the content changes", async () => {
    const changed = thread.map((message) => ({ ...message }));
    changed[1].ciphertext = thread[0].ciphertext;
    expect(await verifyThread(changed, options)).toMatchObject({ ok: false, index: 1, reason: "content was changed" });
  });

  it("are found when the hash is recomputed after the change", async () => {
    const changed = thread.map((message) => ({ ...message }));
    changed[2].sentAt += 1n;
    changed[2].hash = hashMessage(changed[2], CHAIN_ID);
    expect(await verifyThread(changed, options)).toMatchObject({ ok: false, index: 2, reason: "not signed by its sender" });
  });

  it("are found when someone else signs in the sender's name", async () => {
    const forged = thread.slice(0, 2);
    forged.push(
      await composeMessage({
        chainId: CHAIN_ID,
        thread: THREAD,
        previous: forged.at(-1),
        from: alice.address,
        to: bob.address,
        plaintext: "Never mind, the bug is invalid.",
        privateKey: keys.get(eve)!.privateKey,
        peerPublicKey: keys.get(bob)!.publicKey,
        sign: (data) => eve.signTypedData(data),
      }),
    );
    expect(await verifyThread(forged, options)).toMatchObject({ ok: false, index: 2, reason: "not signed by its sender" });
  });

  it("are found when an outsider joins the thread", async () => {
    const message = await send(eve, bob, "Hello", thread);
    expect(await verifyThread([...thread, message], options)).toMatchObject({
      ok: false,
      index: 3,
      reason: "sender or recipient is not a participant",
    });
  });

  it("are found when a message comes from another thread", async () => {
    const moved = thread.map((message) => ({ ...message }));
    moved[0].thread = "submission-8";
    expect(await verifyThread(moved, options)).toMatchObject({ ok: false, index: 0, reason: "belongs to another thread" });
  });
});

describe("removed messages", () => {
  it("are found in the middle", async () => {
    expect(await verifyThread([thread[0], thread[2]], options)).toMatchObject({ ok: false, index: 1 });
  });

  it("are found at the start", async () => {
    expect(await verifyThread(thread.slice(1), options)).toMatchObject({ ok: false, index: 0 });
  });

  it("are found at the end when they are anchored on-chain", async () => {
    expect(await verifyThread(thread.slice(0, 2), { ...options, anchoredHash: thread[2].hash })).toMatchObject({
      ok: false,
      index: 2,
      reason: "the anchored message is missing",
    });
  });
});

describe("reordered messages", () => {
  it("are found when two messages swap places", async () => {
    expect(await verifyThread([thread[0], thread[2], thread[1]], options)).toMatchObject({ ok: false, index: 1 });
  });

  it("are found when the index is changed to match the new place", async () => {
    const reordered = [thread[0], { ...thread[2], index: 1n }, { ...thread[1], index: 2n }];
    expect(await verifyThread(reordered, options)).toMatchObject({
      ok: false,
      index: 1,
      reason: "does not link to the previous message",
    });
  });

  it("are found when a message is inserted twice", async () => {
    expect(await verifyThread([thread[0], thread[1], thread[1], thread[2]], options)).toMatchObject({
      ok: false,
      index: 2,
    });
  });
});
