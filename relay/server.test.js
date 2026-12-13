import assert from "node:assert/strict";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { after, before, describe, it } from "node:test";
import { createRelay } from "./server.js";

const ZERO = `0x${"0".repeat(64)}`;
const hash = (n) => `0x${n.toString(16).padStart(64, "0")}`;
const message = (thread, index, prevHash) => ({ thread, index: String(index), prevHash, hash: hash(index + 1), signature: "0x01" });

function start(options) {
  const server = createRelay(options);
  return new Promise((resolve) =>
    server.listen(0, "127.0.0.1", () => resolve({ server, url: `http://127.0.0.1:${server.address().port}` })),
  );
}

const post = (url, thread, body) =>
  fetch(`${url}/threads/${thread}/messages`, { method: "POST", body: typeof body === "string" ? body : JSON.stringify(body) });

describe("relay", () => {
  let relay;
  before(async () => (relay = await start()));
  after(() => relay.server.close());

  it("returns an empty list for a new thread", async () => {
    const response = await fetch(`${relay.url}/threads/new/messages`);
    assert.equal(response.status, 200);
    assert.deepEqual(await response.json(), []);
  });

  it("stores messages in order", async () => {
    assert.equal((await post(relay.url, "a", message("a", 0, ZERO))).status, 201);
    assert.equal((await post(relay.url, "a", message("a", 1, hash(1)))).status, 201);
    const messages = await (await fetch(`${relay.url}/threads/a/messages`)).json();
    assert.deepEqual(messages.map((m) => m.index), ["0", "1"]);
  });

  it("refuses a second message with the same index", async () => {
    await post(relay.url, "b", message("b", 0, ZERO));
    const response = await post(relay.url, "b", message("b", 0, ZERO));
    assert.equal(response.status, 409);
  });

  it("refuses a message that does not link to the last one", async () => {
    await post(relay.url, "c", message("c", 0, ZERO));
    assert.equal((await post(relay.url, "c", message("c", 1, hash(99)))).status, 409);
  });

  it("refuses a message for another thread, without a hash, or not JSON", async () => {
    assert.equal((await post(relay.url, "d", message("other", 0, ZERO))).status, 400);
    assert.equal((await post(relay.url, "d", { ...message("d", 0, ZERO), hash: "x" })).status, 400);
    assert.equal((await post(relay.url, "d", "{")).status, 400);
  });

  it("refuses invalid thread names and large bodies", async () => {
    assert.equal((await fetch(`${relay.url}/threads/${"x".repeat(200)}/messages`)).status, 400);
    const big = { ...message("e", 0, ZERO), ciphertext: `0x${"ab".repeat(40_000)}` };
    assert.equal((await post(relay.url, "e", big)).status, 413);
  });
});

describe("relay with a data file", () => {
  const dir = mkdtempSync(join(tmpdir(), "relay-"));
  after(() => rmSync(dir, { recursive: true }));

  it("keeps messages across restarts", async () => {
    const dataFile = join(dir, "messages.jsonl");
    const first = await start({ dataFile });
    await post(first.url, "f", message("f", 0, ZERO));
    first.server.close();

    const second = await start({ dataFile });
    const messages = await (await fetch(`${second.url}/threads/f/messages`)).json();
    second.server.close();
    assert.equal(messages.length, 1);
  });
});
