// Local stand-in for the deployed worker (tests only): the real handle() from src/index.js with an
// in-memory KV on 127.0.0.1. Usage: node tools/local-server.mjs <port> <throwaway group code> <read token>
// The code is a throwaway code of the test; its feedback group is put on the allow list.
import http from "node:http";
import { webcrypto } from "node:crypto";
if (!globalThis.crypto) globalThis.crypto = webcrypto;
const { handle } = await import("../src/index.js");
const { deriveFeedback } = await import("./derive.mjs");

const [port, code, token] = process.argv.slice(2);
const m = new Map();
const kv = {
  get: async (k, type) => (m.has(k) ? (type === "json" ? JSON.parse(m.get(k).v) : m.get(k).v) : null),
  getWithMetadata: async (k) => (m.has(k) ? { value: m.get(k).v, metadata: m.get(k).meta } : null),
  put: async (k, v, o = {}) => { m.set(k, { v, meta: o.metadata }); },
  delete: async (k) => { m.delete(k); },
  list: async ({ prefix }) => ({ keys: [...m.keys()].filter((k) => k.startsWith(prefix)).map((name) => ({ name, metadata: m.get(name).meta })), list_complete: true }),
};
const env = { FEEDBACK: kv, READ_TOKEN: token };
const { group, key } = await deriveFeedback(code);
await kv.put("allow:" + group, JSON.stringify({ key }));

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
