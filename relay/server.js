// Relay for off-chain messages (D-38). It stores and returns the encrypted, signed messages of
// each thread. It does not check signatures: clients verify every thread themselves (D-20, D-21).
// It only keeps each thread a single chain, so that two senders cannot both append message n.

import { appendFileSync, existsSync, mkdirSync, readFileSync } from "node:fs";
import { createServer } from "node:http";
import { dirname } from "node:path";
import { fileURLToPath } from "node:url";

const ZERO_HASH = `0x${"0".repeat(64)}`;
const THREAD = /^[A-Za-z0-9:._-]{1,128}$/;
const HASH = /^0x[0-9a-f]{64}$/;
const MAX_BODY = 64 * 1024;

/**
 * @param {{ dataFile?: string }} [options] Messages are appended to dataFile (JSON lines) and
 *   loaded from it on start. Without it they are kept in memory only.
 */
export function createRelay({ dataFile } = {}) {
  /** @type {Map<string, any[]>} */
  const threads = new Map();

  if (dataFile && existsSync(dataFile)) {
    for (const line of readFileSync(dataFile, "utf8").split("\n")) {
      if (line.trim() === "") continue;
      const message = JSON.parse(line);
      threads.set(message.thread, [...(threads.get(message.thread) ?? []), message]);
    }
  }

  function append(thread, message) {
    const messages = threads.get(thread) ?? [];
    if (typeof message !== "object" || message === null || message.thread !== thread) {
      return [400, { error: "The message must belong to this thread." }];
    }
    if (typeof message.hash !== "string" || !HASH.test(message.hash)) {
      return [400, { error: "The message needs a hash." }];
    }
    const last = messages.at(-1);
    if (message.index !== String(messages.length) || message.prevHash !== (last?.hash ?? ZERO_HASH)) {
      return [409, { error: "The thread has changed. Load it again.", length: messages.length }];
    }
    messages.push(message);
    threads.set(thread, messages);
    if (dataFile) {
      mkdirSync(dirname(dataFile), { recursive: true });
      appendFileSync(dataFile, `${JSON.stringify(message)}\n`);
    }
    return [201, message];
  }

  return createServer((request, response) => {
    const send = (status, body) => {
      response.writeHead(status, {
        "content-type": "application/json",
        "access-control-allow-origin": "*",
        "access-control-allow-methods": "GET, POST, OPTIONS",
        "access-control-allow-headers": "content-type",
      });
      response.end(body === undefined ? undefined : JSON.stringify(body));
    };

    const match = /^\/threads\/([^/]+)\/messages$/.exec(new URL(request.url ?? "/", "http://relay").pathname);
    if (request.method === "OPTIONS") return send(204);
    if (!match) return send(404, { error: "Not found." });
    let thread;
    try {
      thread = decodeURIComponent(match[1]);
    } catch {
      return send(400, { error: "Invalid thread." });
    }
    if (!THREAD.test(thread)) return send(400, { error: "Invalid thread." });

    if (request.method === "GET") return send(200, threads.get(thread) ?? []);
    if (request.method !== "POST") return send(405, { error: "Method not allowed." });

    let body = "";
    let tooLarge = false;
    request.setEncoding("utf8");
    request.on("data", (chunk) => {
      if (!tooLarge) body += chunk;
      if (body.length > MAX_BODY && !tooLarge) {
        tooLarge = true;
        body = "";
        response.setHeader("connection", "close");
        send(413, { error: "The message is too large." });
        request.resume(); // discard the rest
      }
    });
    request.on("end", () => {
      if (tooLarge) return;
      let message;
      try {
        message = JSON.parse(body);
      } catch {
        return send(400, { error: "The body must be JSON." });
      }
      send(...append(thread, message));
    });
  });
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const port = Number(process.env.RELAY_PORT ?? 8787);
  const dataFile = process.env.RELAY_DATA ?? fileURLToPath(new URL("./data/messages.jsonl", import.meta.url));
  const host = process.env.RELAY_HOST ?? "127.0.0.1";
  createRelay({ dataFile }).listen(port, host, () => {
    console.log(`Relay listening on http://${host}:${port}, messages in ${dataFile}`);
  });
}
