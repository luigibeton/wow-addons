// Local stand-in for the deployed worker (tests only): the real handle() from src/index.js with
// in-memory KV and Guard on 127.0.0.1, without Workers AI (quarantine views stay "wartet").
// Usage: node tools/local-server.mjs <port> <throwaway group code> <read token> <admin token>
// The code is a throwaway code of the test; its feedback group is put on the allow list.
import http from "node:http";
import { webcrypto } from "node:crypto";
if (!globalThis.crypto) globalThis.crypto = webcrypto;
const { handle } = await import("../src/index.js");
const { deriveFeedback } = await import("./derive.mjs");
const { memKV, memGuard } = await import("./memory-env.mjs");

const [port, code, token, adminToken] = process.argv.slice(2);
const env = { FEEDBACK: memKV(), GUARD: memGuard(), READ_TOKEN: token, ADMIN_TOKEN: adminToken };
const { group, key } = await deriveFeedback(code);
await env.FEEDBACK.put("allow:" + group, JSON.stringify({ key }));

http.createServer(async (req, res) => {
  const chunks = [];
  for await (const c of req) chunks.push(c);
  const body = Buffer.concat(chunks);
  const r = await handle(new Request("http://127.0.0.1" + req.url, {
    method: req.method, headers: req.headers, body: ["GET", "HEAD"].includes(req.method) ? undefined : body,
  }), env);
  res.writeHead(r.status, Object.fromEntries(r.headers));
  res.end(Buffer.from(await r.arrayBuffer()));
}).listen(Number(port), "127.0.0.1");
