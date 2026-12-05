// Unit tests for the feedback worker with in-memory KV and Guard. Node 18+: npm test
// The group codes here are throwaway codes made up for the tests, never a real group's code.
import test from "node:test";
import assert from "node:assert/strict";
import { webcrypto, createHash, randomBytes } from "node:crypto";
if (!globalThis.crypto) globalThis.crypto = webcrypto;
const { handle, LIMITS, canonical, sign, readBody, ids, newID } = await import("../src/index.js");
const { deriveFeedback } = await import("../tools/derive.mjs");
const { memKV, memGuard } = await import("../tools/memory-env.mjs");

const CODE = "GS-AAAA-BBBB-CCCC-DDDD-EEEE-FFFF-GGGG-HHHH"; // throwaway, allowed in the tests
const OTHER = "GS-ZZZZ-YYYY-XXXX-WWWW-VVVV-TTTT-SSSS-RRRR"; // throwaway, valid but not allowed
const TOKEN = "test-read-token-0123456789";
const ADMIN = "test-admin-token-9876543210";
const DEV = "d".repeat(32);
const NOW = 1_800_000_000_000;

async function setup() {
  const env = { FEEDBACK: memKV(), GUARD: memGuard(), READ_TOKEN: TOKEN, ADMIN_TOKEN: ADMIN };
  const g = await deriveFeedback(CODE);
  await env.FEEDBACK.put("allow:" + g.group, JSON.stringify({ key: g.key }));
  return env;
}

// signed: a request exactly as the launcher builds it.
async function signed(code, path, body, { now = NOW, nonce = randomBytes(16).toString("hex"), device = DEV } = {}) {
  const { group, key } = await deriveFeedback(code);
  const raw = body === undefined ? "" : typeof body === "string" ? body : JSON.stringify(body);
  const time = String(Math.floor(now / 1000));
  const hash = createHash("sha256").update(raw).digest("hex");
  const sig = await sign(key, canonical(path, group, device, time, nonce, hash));
  return new Request("https://x" + path, {
    method: "POST", body: raw,
    headers: { "x-qb-group": group, "x-qb-device": device, "x-qb-time": time, "x-qb-nonce": nonce, "x-qb-sig": sig },
  });
}

const report = (over = {}) => ({
  v: 1, kind: "bug", addon: "TankList", text: "Zauber fehlt", launcher: "0.9.0", os: "darwin/arm64 14.2",
  attachments: [{ name: "tanklist-debug-konto1.txt", text: "12.345 debug on\n12.400 UNIT_SPELLCAST_START nameplate1" }],
  ...over,
});
// admin: the quarantine view with READ_TOKEN, raw reports, allow and block with ADMIN_TOKEN (or the token given).
const admin = (path, method = "GET", body, token = path.startsWith("/v1/admin/quarantine") ? TOKEN : ADMIN) => new Request("https://x" + path, {
  method, body: body && JSON.stringify(body), headers: { authorization: "Bearer " + token },
});

test("a signed report of an allowed group is stored with all attachments and a number", async () => {
  const env = await setup();
  const png = Buffer.from([0x89, 0x50, 0x4e, 0x47, 1, 2, 3]);
  const r = await handle(await signed(CODE, "/v1/feedback", report({ shot: { name: "shot.png", type: "image/png", data: png.toString("base64") } })), env, NOW);
  assert.equal(r.status, 200);
  const { id } = await r.json();
  assert.match(id, /^FB-[0-9A-Z]{4}(-[0-9A-Z]{4}){3}$/);
  const got = await (await handle(admin("/v1/admin/feedback/" + id), env, NOW)).json();
  assert.equal(got.text, "Zauber fehlt");
  assert.equal(got.attachments[0].text, "12.345 debug on\n12.400 UNIT_SPELLCAST_START nameplate1");
  assert.deepEqual(got.shot, { name: "shot.png", type: "image/png", size: png.length });
  const shot = await handle(admin(`/v1/admin/feedback/${id}/shot`), env, NOW);
  assert.equal(shot.headers.get("content-type"), "image/png");
  assert.deepEqual(Buffer.from(await shot.arrayBuffer()), png);
  const list = await (await handle(admin("/v1/admin/feedback"), env, NOW)).json();
  assert.deepEqual(list.items.map((i) => i.id), [id]);
});

test("hello: 204 for the allowed group, the same bare 403 for everyone else", async () => {
  const env = await setup();
  assert.equal((await handle(await signed(CODE, "/v1/hello"), env, NOW)).status, 204);
  const other = await handle(await signed(OTHER, "/v1/hello"), env, NOW);
  assert.equal(other.status, 403);
  assert.equal(await other.text(), "", "no explaining text for strangers");
});

test("a report without group code (no signature) is rejected", async () => {
  const env = await setup();
  const r = await handle(new Request("https://x/v1/feedback", { method: "POST", body: JSON.stringify(report()) }), env, NOW);
  assert.equal(r.status, 403);
  assert.equal(await r.text(), "");
  assert.equal([...env.FEEDBACK.m.keys()].filter((k) => k.startsWith("f:")).length, 0);
});

test("a report with a foreign (valid, not allowed) group code is rejected", async () => {
  const env = await setup();
  const r = await handle(await signed(OTHER, "/v1/feedback", report()), env, NOW);
  assert.equal(r.status, 403);
  assert.equal(await r.text(), "");
});

test("a forged signature (allowed group id, wrong key) is rejected", async () => {
  const env = await setup();
  const req = await signed(CODE, "/v1/feedback", report());
  const h = new Headers(req.headers);
  h.set("x-qb-sig", "0".repeat(64));
  assert.equal((await handle(new Request(req.url, { method: "POST", headers: h, body: JSON.stringify(report()) }), env, NOW)).status, 403);
  // body changed after signing
  const req2 = await signed(CODE, "/v1/feedback", report());
  assert.equal((await handle(new Request(req2.url, { method: "POST", headers: req2.headers, body: JSON.stringify(report({ text: "anders" })) }), env, NOW)).status, 403);
  // a signature of /v1/hello does not work for /v1/feedback
  const hello = await signed(CODE, "/v1/hello", report());
  assert.equal((await handle(new Request("https://x/v1/feedback", { method: "POST", headers: hello.headers, body: JSON.stringify(report()) }), env, NOW)).status, 403);
});

test("a replayed report is rejected (same nonce), an old one too (time window)", async () => {
  const env = await setup();
  const nonce = "a".repeat(32);
  assert.equal((await handle(await signed(CODE, "/v1/feedback", report(), { nonce }), env, NOW)).status, 200);
  assert.equal((await handle(await signed(CODE, "/v1/feedback", report(), { nonce }), env, NOW + 1000)).status, 403);
  const late = await signed(CODE, "/v1/feedback", report(), { now: NOW - (LIMITS.skewSeconds + 5) * 1000 });
  assert.equal((await handle(late, env, NOW)).status, 403);
  const early = await signed(CODE, "/v1/feedback", report(), { now: NOW + (LIMITS.skewSeconds + 5) * 1000 });
  assert.equal((await handle(early, env, NOW)).status, 403);
  assert.equal([...env.FEEDBACK.m.keys()].filter((k) => k.startsWith("f:")).length, 1);
});

test("oversized reports are rejected", async () => {
  const env = await setup();
  const big = (over) => signed(CODE, "/v1/feedback", report(over));
  assert.equal((await handle(await big({ text: "x".repeat(LIMITS.maxText + 1) }), env, NOW)).status, 413);
  assert.equal((await handle(await big({ attachments: [{ name: "a.txt", text: "x".repeat(LIMITS.maxAttachment + 1) }] }), env, NOW)).status, 413);
  const many = Array.from({ length: 4 }, (_, i) => ({ name: `a${i}.txt`, text: "x".repeat(LIMITS.maxAttachment) }));
  assert.equal((await handle(await big({ attachments: many }), env, NOW)).status, 413);
  const shot = Buffer.alloc(LIMITS.maxShot + 10).toString("base64");
  assert.equal((await handle(await big({ shot: { name: "s.png", type: "image/png", data: shot } }), env, NOW)).status, 413);
  // a body over the hard limit is dropped before anything else, with the bare 403
  const huge = await signed(CODE, "/v1/feedback", "x".repeat(LIMITS.maxBody + 1));
  const r = await handle(huge, env, NOW);
  assert.equal(r.status, 403);
  assert.equal([...env.FEEDBACK.m.keys()].filter((k) => k.startsWith("f:")).length, 0);
});

test("reports per device and day are limited", async () => {
  const env = await setup();
  let last;
  for (let i = 0; i <= LIMITS.perDeviceDay; i++) last = await handle(await signed(CODE, "/v1/feedback", report()), env, NOW + i);
  assert.equal(last.status, 429);
  const otherDevice = await handle(await signed(CODE, "/v1/feedback", report(), { device: "e".repeat(32) }), env, NOW);
  assert.equal(otherDevice.status, 200);
  const nextDay = await handle(await signed(CODE, "/v1/feedback", report(), { now: NOW + 86400e3 }), env, NOW + 86400e3);
  assert.equal(nextDay.status, 200);
});

test("blocking a device or the group, without a release", async () => {
  const env = await setup();
  const { group } = await deriveFeedback(CODE);
  assert.equal((await handle(admin("/v1/admin/block", "POST", { kind: "device", id: DEV, on: true }), env, NOW)).status, 200);
  assert.equal((await handle(await signed(CODE, "/v1/feedback", report()), env, NOW)).status, 403);
  assert.equal((await handle(await signed(CODE, "/v1/feedback", report(), { device: "e".repeat(32) }), env, NOW)).status, 200);
  await handle(admin("/v1/admin/block", "POST", { kind: "device", id: DEV, on: false }), env, NOW);
  assert.equal((await handle(await signed(CODE, "/v1/feedback", report()), env, NOW)).status, 200);
  await handle(admin("/v1/admin/block", "POST", { kind: "group", id: group, on: true }), env, NOW);
  assert.equal((await handle(await signed(CODE, "/v1/hello"), env, NOW)).status, 403);
});

test("changing the code: allow the new group, remove the old one", async () => {
  const env = await setup();
  const old = await deriveFeedback(CODE), neu = await deriveFeedback(OTHER);
  assert.equal((await handle(admin("/v1/admin/allow", "POST", { group: neu.group, key: neu.key }), env, NOW)).status, 200);
  assert.equal((await handle(admin("/v1/admin/allow/" + old.group, "DELETE"), env, NOW)).status, 200);
  assert.equal((await handle(await signed(OTHER, "/v1/hello"), env, NOW)).status, 204);
  assert.equal((await handle(await signed(CODE, "/v1/hello"), env, NOW)).status, 403);
});

test("reading the quarantine view needs the read token", async () => {
  const env = await setup();
  const r = (auth) => new Request("https://x/v1/admin/quarantine", { headers: auth ? { authorization: auth } : {} });
  assert.equal((await handle(r(), env, NOW)).status, 403);
  assert.equal((await handle(r("Bearer wrong-token-0123456789"), env, NOW)).status, 403);
  assert.equal((await handle(r("Bearer " + TOKEN), env, NOW)).status, 200);
  assert.equal((await handle(r("Bearer "), { FEEDBACK: memKV() }, NOW)).status, 403, "no READ_TOKEN set: closed");
});

test("roles: READ_TOKEN only reads the quarantine view, ADMIN_TOKEN reads raw reports, allows and blocks", async () => {
  const env = await setup();
  const g = await deriveFeedback(OTHER);
  const allow = (tok) => admin("/v1/admin/allow", "POST", { group: g.group, key: g.key }, tok);
  const block = (tok) => admin("/v1/admin/block", "POST", { kind: "device", id: DEV, on: true }, tok);
  const unblock = (tok) => admin("/v1/admin/block", "POST", { kind: "device", id: DEV, on: false }, tok);
  const remove = (tok) => admin("/v1/admin/allow/" + g.group, "DELETE", undefined, tok);
  for (const tok of [TOKEN, "wrong-token-0123456789", ""]) {
    for (const req of [allow(tok), block(tok), unblock(tok), remove(tok)]) {
      const r = await handle(req, env, NOW);
      assert.equal(r.status, 403, `${req.method} ${req.url} with ${tok || "no token"}`);
      assert.equal(await r.text(), "");
    }
  }
  assert.equal(env.FEEDBACK.m.has("allow:" + g.group), false, "read token allowed nothing");
  assert.equal(env.FEEDBACK.m.has("block:d:" + DEV), false, "read token blocked nothing");
  assert.equal((await handle(new Request("https://x/v1/admin/allow", { method: "POST", body: "{}" }), env, NOW)).status, 403, "no Authorization");
  // ADMIN_TOKEN: allow, block, unblock, remove work; reading does not
  assert.equal((await handle(allow(ADMIN), env, NOW)).status, 200);
  assert.equal((await handle(block(ADMIN), env, NOW)).status, 200);
  assert.equal(env.FEEDBACK.m.has("block:d:" + DEV), true);
  assert.equal((await handle(unblock(ADMIN), env, NOW)).status, 200);
  assert.equal(env.FEEDBACK.m.has("block:d:" + DEV), false);
  assert.equal((await handle(remove(ADMIN), env, NOW)).status, 200);
  assert.equal((await handle(admin("/v1/admin/feedback", "GET", undefined, ADMIN), env, NOW)).status, 200, "admin token reads raw");
  assert.equal((await handle(admin("/v1/admin/feedback", "GET", undefined, TOKEN), env, NOW)).status, 403, "read token never reads raw");
  assert.equal((await handle(admin("/v1/admin/quarantine", "GET", undefined, TOKEN), env, NOW)).status, 200);
  assert.equal((await handle(admin("/v1/admin/quarantine", "GET", undefined, ADMIN), env, NOW)).status, 403, "admin token has no quarantine role");
});

test("without ADMIN_TOKEN (or with ADMIN_TOKEN = READ_TOKEN) nobody can allow or block", async () => {
  const g = await deriveFeedback(OTHER);
  for (const extra of [{ ADMIN_TOKEN: undefined }, { ADMIN_TOKEN: "" }, { ADMIN_TOKEN: "short" }, { ADMIN_TOKEN: TOKEN }]) {
    const env = { ...(await setup()), ...extra };
    for (const tok of [TOKEN, ADMIN, "short", ""]) {
      assert.equal((await handle(admin("/v1/admin/allow", "POST", { group: g.group, key: g.key }, tok), env, NOW)).status, 403);
      assert.equal((await handle(admin("/v1/admin/block", "POST", { kind: "group", id: g.group, on: true }, tok), env, NOW)).status, 403);
    }
    assert.equal(env.FEEDBACK.m.has("allow:" + g.group), false);
  }
  // READ_TOKEN = ADMIN_TOKEN also closes reading: one secret must never hold both roles
  const same = { ...(await setup()), ADMIN_TOKEN: TOKEN };
  assert.equal((await handle(admin("/v1/admin/quarantine"), same, NOW)).status, 403);
  assert.equal((await handle(admin("/v1/admin/feedback", "GET", undefined, TOKEN), same, NOW)).status, 403);
});

test("validation of group members' reports", async () => {
  const env = await setup();
  const send = async (over) => (await handle(await signed(CODE, "/v1/feedback", report(over)), env, NOW)).status;
  assert.equal(await send({ kind: "spam" }), 400);
  assert.equal(await send({ attachments: [{ name: "../x", text: "" }] }), 400);
  assert.equal(await send({ shot: { name: "s.svg", type: "image/svg+xml", data: "AAAA" } }), 400);
  assert.equal(await send({ text: "", attachments: [] }), 400);
  assert.equal((await handle(await signed(CODE, "/v1/feedback", "not json"), env, NOW)).status, 400);
});

// A body sent in chunks without Content-Length; counts how many 1 MiB chunks were pulled.
function chunked(req, mib) {
  const c = { pulled: 0 };
  const headers = new Headers(req.headers);
  headers.delete("content-length");
  const body = new ReadableStream({
    pull(ctrl) { if (c.pulled < mib) { c.pulled++; ctrl.enqueue(new Uint8Array(1 << 20)); } else ctrl.close(); },
  });
  return { req: new Request(req.url, { method: "POST", headers, body, duplex: "half" }), c };
}

test("a chunked body without Content-Length is cut at the limit, not buffered", async () => {
  const env = await setup();
  const { req, c } = chunked(await signed(CODE, "/v1/feedback", ""), 64);
  const r = await handle(req, env, NOW);
  assert.equal(r.status, 403);
  assert.ok(c.pulled <= LIMITS.maxBody / (1 << 20) + 2, `pulled ${c.pulled} MiB`);
  // readBody itself: stops after max, small bodies come through whole
  assert.equal(await readBody(chunked(new Request("https://x/", { method: "POST" }), 3).req, 2 << 20), null);
  const small = await readBody(new Request("https://x/", { method: "POST", body: "abc" }), 10);
  assert.equal(new TextDecoder().decode(small), "abc");
});

test("the body of a foreign group or a stale request is not read at all", async () => {
  const env = await setup();
  for (const req of [await signed(OTHER, "/v1/feedback", ""), await signed(CODE, "/v1/feedback", "", { now: NOW - 3600e3 })]) {
    const { req: big, c } = chunked(req, 64);
    assert.equal((await handle(big, env, NOW)).status, 403);
    assert.ok(c.pulled <= 1, `pulled ${c.pulled} MiB`);
  }
  // Content-Length over the limit: rejected without reading
  const req = await signed(CODE, "/v1/feedback", "");
  const h = new Headers(req.headers);
  h.set("content-length", String(LIMITS.maxBody + 1));
  assert.equal((await handle(new Request(req.url, { method: "POST", headers: h }), env, NOW)).status, 403);
});

test("parallel replays of one report: exactly one is stored (Guard is atomic)", async () => {
  const env = await setup();
  const nonce = "b".repeat(32);
  const reqs = await Promise.all(Array.from({ length: 8 }, () => signed(CODE, "/v1/feedback", report(), { nonce })));
  const res = await Promise.all(reqs.map((q) => handle(q, env, NOW)));
  assert.deepEqual(res.map((r) => r.status).sort(), [200, 403, 403, 403, 403, 403, 403, 403]);
  assert.equal([...env.FEEDBACK.m.keys()].filter((k) => k.startsWith("f:")).length, 1);
});

test("parallel reports cannot exceed the daily limit", async () => {
  const env = await setup();
  const reqs = await Promise.all(Array.from({ length: LIMITS.perDeviceDay + 5 }, () => signed(CODE, "/v1/feedback", report())));
  const res = await Promise.all(reqs.map((q) => handle(q, env, NOW)));
  assert.equal(res.filter((r) => r.status === 200).length, LIMITS.perDeviceDay);
  assert.equal(res.filter((r) => r.status === 429).length, 5);
});

test("a retry of the same report (same rid, new nonce) gets the same number and is stored once", async () => {
  const env = await setup();
  const rid = "c".repeat(32);
  const a = await (await handle(await signed(CODE, "/v1/feedback", report({ rid })), env, NOW)).json();
  const b = await (await handle(await signed(CODE, "/v1/feedback", report({ rid })), env, NOW + 30e3)).json();
  assert.equal(a.id, b.id);
  assert.equal([...env.FEEDBACK.m.keys()].filter((k) => k.startsWith("f:")).length, 1);
  // the retry did not count against the daily limit
  let ok = 0;
  for (let i = 0; i < LIMITS.perDeviceDay; i++) if ((await handle(await signed(CODE, "/v1/feedback", report()), env, NOW)).status === 200) ok++;
  assert.equal(ok, LIMITS.perDeviceDay - 1);
  assert.equal((await handle(await signed(CODE, "/v1/feedback", report({ rid: "nothex" })), env, NOW)).status, 400);
});

test("feedback numbers: 80 random bits, and a number in use is never overwritten (other group)", async () => {
  const seen = new Set();
  for (let i = 0; i < 2000; i++) seen.add(newID());
  assert.equal(seen.size, 2000);
  for (const id of seen) assert.match(id, /^FB-[0-9A-HJKMNP-TV-Z]{4}(-[0-9A-HJKMNP-TV-Z]{4}){3}$/);
  // force a collision: both groups' first candidate is the same number
  const env = await setup();
  const other = await deriveFeedback(OTHER);
  await env.FEEDBACK.put("allow:" + other.group, JSON.stringify({ key: other.key }));
  const queue = ["FB-AAAA-AAAA-AAAA-AAAA", "FB-AAAA-AAAA-AAAA-AAAA", "FB-BBBB-BBBB-BBBB-BBBB"];
  ids.next = () => queue.shift() || newID();
  try {
    const a = await (await handle(await signed(CODE, "/v1/feedback", report({ text: "von Gruppe A", rid: "1".repeat(32) })), env, NOW)).json();
    const b = await (await handle(await signed(OTHER, "/v1/feedback", report({ text: "von Gruppe B", rid: "1".repeat(32) })), env, NOW)).json();
    assert.equal(a.id, "FB-AAAA-AAAA-AAAA-AAAA");
    assert.equal(b.id, "FB-BBBB-BBBB-BBBB-BBBB");
    const ra = await (await handle(admin("/v1/admin/feedback/" + a.id), env, NOW)).json();
    const rb = await (await handle(admin("/v1/admin/feedback/" + b.id), env, NOW)).json();
    assert.equal(ra.text, "von Gruppe A", "report of group A not overwritten");
    assert.equal(rb.text, "von Gruppe B");
    // a retry of group A (same rid) still resolves to A's report
    const again = await (await handle(await signed(CODE, "/v1/feedback", report({ text: "von Gruppe A", rid: "1".repeat(32) })), env, NOW)).json();
    assert.equal(again.id, a.id);
  } finally {
    ids.next = newID;
  }
});

test("derivation matches the launcher (fixed vector of a throwaway code)", async () => {
  const d = await deriveFeedback(CODE);
  assert.equal(d.group, VECTOR.group);
  assert.equal(d.key, VECTOR.mac);
});

// Same values in Companion/app/feedback_test.go (TestFeedbackKeyVector).
const VECTOR = { group: "dd3e516da0591198170ac51e8f6b48c4", mac: "4d2205c57685892e4f2f87bd820c7a71ce18077df29cf2a7bf9c9917cc9cbcaf" };
