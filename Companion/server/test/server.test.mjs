// Unit tests for the worker logic with an in-memory KV. Node 18+: node --test test/
import test from "node:test";
import assert from "node:assert/strict";
import { handle, LIMITS, resetMemoryLimits } from "../src/index.js";

function memKV() {
  const m = new Map();
  let writes = 0;
  return {
    get: async (k, type) => (m.has(k) ? (type === "json" ? JSON.parse(m.get(k)) : m.get(k)) : null),
    put: async (k, v) => { writes++; m.set(k, v); },
    writes: () => writes,
  };
}
const G = "0123456789abcdef0123456789abcdef";
const C1 = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
const C2 = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
const CT = "A".repeat(60);
const req = (method, path, body) => new Request("https://x" + path, {
  method, body: body === undefined ? undefined : JSON.stringify(body),
  headers: body === undefined ? {} : { "content-type": "application/json" },
});
const call = async (env, method, path, body, now) => {
  const r = await handle(req(method, path, body), env, now);
  return { status: r.status, body: await r.json() };
};

test("put and get, keep the higher version", async () => {
  resetMemoryLimits();
  const env = { STATE: memKV() };
  assert.deepEqual((await call(env, "PUT", `/g/${G}/${C1}`, { v: 3, ct: CT })).body, { stored: true, v: 3 });
  assert.deepEqual((await call(env, "PUT", `/g/${G}/${C1}`, { v: 2, ct: CT })).body, { stored: false, v: 3 });
  assert.deepEqual((await call(env, "PUT", `/g/${G}/${C1}`, { v: 3, ct: CT + "B" })).body, { stored: false, v: 3 });
  await call(env, "PUT", `/g/${G}/${C2}`, { v: 1, ct: CT });
  const g = await call(env, "GET", `/g/${G}`);
  assert.equal(g.status, 200);
  assert.equal(g.body.chars[C1].v, 3);
  assert.equal(g.body.chars[C1].ct, CT);
  assert.equal(g.body.chars[C2].v, 1);
  assert.equal(env.STATE.writes(), 2, "rejected puts do not write");
});

test("unknown group is empty", async () => {
  resetMemoryLimits();
  const g = await call({ STATE: memKV() }, "GET", `/g/${G}`);
  assert.deepEqual(g.body.chars, {});
});

test("validation", async () => {
  resetMemoryLimits();
  const env = { STATE: memKV() };
  assert.equal((await call(env, "GET", `/g/XYZ`)).status, 404);
  assert.equal((await call(env, "PUT", `/g/${G}/${C1}`, { v: 0, ct: CT })).status, 400);
  assert.equal((await call(env, "PUT", `/g/${G}/${C1}`, { v: 1.5, ct: CT })).status, 400);
  assert.equal((await call(env, "PUT", `/g/${G}/${C1}`, { v: 1, ct: "not base64!" + CT })).status, 400);
  assert.equal((await call(env, "PUT", `/g/${G}/${C1}`, { v: 1, ct: "A".repeat(LIMITS.maxCt + 4) })).status, 413);
  assert.equal((await call(env, "DELETE", `/g/${G}/${C1}`)).status, 405);
  assert.equal((await call(env, "GET", `/health`)).status, 200);
});

test("max characters per group", async () => {
  resetMemoryLimits();
  const env = { STATE: memKV() };
  for (let i = 0; i < LIMITS.maxChars; i++) {
    const cid = i.toString(16).padStart(32, "0");
    assert.equal((await call(env, "PUT", `/g/${G}/${cid}`, { v: 1, ct: CT }, i * 120e3)).status, 200);
  }
  assert.equal((await call(env, "PUT", `/g/${G}/${C1}`, { v: 1, ct: CT }, 99e6)).status, 413);
});

test("write rate limit per group and hour", async () => {
  resetMemoryLimits();
  const env = { STATE: memKV() };
  let t = 1e12, last;
  for (let v = 1; v <= LIMITS.writesPerHour + 1; v++) last = await call(env, "PUT", `/g/${G}/${C1}`, { v, ct: CT }, t += 1000);
  assert.equal(last.status, 429);
  const later = await call(env, "PUT", `/g/${G}/${C1}`, { v: 999, ct: CT }, t + 3601e3);
  assert.equal(later.status, 200);
});

test("get rate limit", async () => {
  resetMemoryLimits();
  const env = { STATE: memKV() };
  let s;
  for (let i = 0; i <= LIMITS.getsPer10Min; i++) s = (await call(env, "GET", `/g/${G}`, undefined, 5e12 + i)).status;
  assert.equal(s, 429);
});
