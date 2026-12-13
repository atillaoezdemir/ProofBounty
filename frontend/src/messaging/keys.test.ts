import type { Hex } from "viem";
import { privateKeyToAccount } from "viem/accounts";
import { describe, expect, it } from "vitest";
import { decrypt, encrypt } from "./encryption";
import { deriveKeyPair, keyDerivationMessage } from "./keys";

// Hardhat test accounts #0 and #1.
const alice = privateKeyToAccount("0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80");
const bob = privateKeyToAccount("0x59c6995e998f97a5a0044966f0945389dc9e86dae88c7a8412f4603b6b78690d");

async function keysOf(account: typeof alice) {
  return deriveKeyPair(await account.signMessage({ message: keyDerivationMessage(account.address) }));
}

describe("key derivation", () => {
  it("gives the same 32-byte key for the same wallet", async () => {
    const first = await keysOf(alice);
    const second = await keysOf(alice);
    expect(first.publicKey).toBe(second.publicKey);
    expect(first.publicKey).toMatch(/^0x[0-9a-f]{64}$/);
  });

  it("gives different keys for different wallets", async () => {
    expect((await keysOf(alice)).publicKey).not.toBe((await keysOf(bob)).publicKey);
  });
});

describe("encryption", () => {
  it("can be read by sender and recipient", async () => {
    const a = await keysOf(alice);
    const b = await keysOf(bob);
    const sealed = encrypt("report: SQL injection in /login", a.privateKey, b.publicKey, "t1");
    expect(decrypt(sealed, b.privateKey, a.publicKey, "t1")).toBe("report: SQL injection in /login");
    expect(decrypt(sealed, a.privateKey, b.publicKey, "t1")).toBe("report: SQL injection in /login");
  });

  it("uses a fresh nonce for every message", async () => {
    const a = await keysOf(alice);
    const b = await keysOf(bob);
    const one = encrypt("same", a.privateKey, b.publicKey, "t1");
    const two = encrypt("same", a.privateKey, b.publicKey, "t1");
    expect(one.ciphertext).not.toBe(two.ciphertext);
  });

  it("cannot be read with another key or in another thread", async () => {
    const a = await keysOf(alice);
    const b = await keysOf(bob);
    const sealed = encrypt("secret", a.privateKey, b.publicKey, "t1");
    const eve = deriveKeyPair(`0x${"11".repeat(65)}`);
    expect(() => decrypt(sealed, eve.privateKey, a.publicKey, "t1")).toThrow();
    expect(() => decrypt(sealed, b.privateKey, a.publicKey, "t2")).toThrow();
  });

  it("rejects a changed ciphertext", async () => {
    const a = await keysOf(alice);
    const b = await keysOf(bob);
    const sealed = encrypt("secret", a.privateKey, b.publicKey, "t1");
    const last = sealed.ciphertext.slice(-2) === "00" ? "01" : "00";
    const ciphertext: Hex = `0x${sealed.ciphertext.slice(2, -2)}${last}`;
    const changed = { ...sealed, ciphertext };
    expect(() => decrypt(changed, b.privateKey, a.publicKey, "t1")).toThrow();
  });

  it("rejects an all-zero public key", async () => {
    const a = await keysOf(alice);
    expect(() => encrypt("x", a.privateKey, `0x${"00".repeat(32)}`, "t1")).toThrow();
  });
});
