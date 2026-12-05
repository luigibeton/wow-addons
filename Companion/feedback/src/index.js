// questbond-feedback: receives "Feedback senden" reports from the Questbond Launcher.
//
// Only members of an allowed group can send. Every request is signed by the launcher:
//   group id  = HKDF(group code, "feedback-id")[:16] as hex   (header x-qb-group)
//   key       = HKDF(group code, "feedback")                   (never sent)
//   x-qb-sig  = HMAC-SHA256(key, "qbfb1\n" + path + "\n" + group + "\n" + device + "\n" +
//                           time + "\n" + nonce + "\n" + sha256hex(body))
// The worker knows the key only for groups on its allow list (KV "allow:<group>" =
// {"key": "<hex>"}); a valid code alone is not enough, anyone can create a new code. The
// group code itself is never stored here. Time window +-5 minutes; every nonce only once and
// the daily counters in a Durable Object per group (Guard, atomic). The body is read only after
// the cheap checks, as a stream that stops at maxBody. Whatever fails before the signature is
// checked, and every replay, gets the same bare 403. A launcher retry of the same report (same
// "rid" in the body, new nonce) gets the same number and is stored once.
//
//   POST /v1/hello      signed, empty body   -> 204 (group allowed, not blocked) | 403
//   POST /v1/feedback   signed, JSON report  -> {id: "FB-XXXX-XXXX-XXXX-XXXX"}
//                       (v1: one free text; v2: three short fields, optionally the answer to a
//                       follow-up question)
//   POST /v1/rueckfragen signed, {ids: [own report numbers, ≤ 20]} -> {items: [{id, fragen:
//                       [{frage: <id of the fixed list>, version}]}]}, only the own group's open ones
// Authorization: Bearer <token>, two Worker secrets with separate rights.
// READ_TOKEN (support bot, reads strangers' texts) gets only the quarantine view, see src/quarantine.js:
//   GET    /v1/admin/quarantine[?cursor=]     -> {items: [{id, t, kind, probe}], cursor}
//   GET    /v1/admin/quarantine/<id>          -> redacted, classified JSON (cached in KV "q:<id>")
// ADMIN_TOKEN (owner only) gets the raw reports and manages groups:
//   GET    /v1/admin/feedback[?cursor=]       -> {items: [{id, t, kind, addon}], cursor}
//   GET    /v1/admin/feedback/<id>            -> the stored report (raw text and attachments)
//   GET    /v1/admin/feedback/<id>/shot       -> the screenshot bytes
//   POST   /v1/admin/allow  {group, key, note, probe} -> allow a group (probe: the daily probe group)
//   DELETE /v1/admin/allow/<group>            -> remove a group
//   POST   /v1/admin/block  {kind: "group"|"device", id, on} -> block / unblock
//   POST   /v1/admin/rueckfrage {id, frage, version?}  -> ask a fixed follow-up question
//   GET    /v1/admin/rueckfrage/<id>          -> the questions of a report (answered or not)
//   DELETE /v1/admin/rueckfrage/<id>          -> withdraw all questions of a report
//
// Receiving uses no AI and does no processing: reports are stored as data. Text and attachments
// live in KV ("f:<id>"), the screenshot as bytes in KV ("s:<id>"). The quarantine view is made
// when it is first read and cached ("q:<id>"). Reports of the probe group live one day.

import { view as quarantineView, QUARANTINE, FELDER, RUECKFRAGEN, VERSION } from "./quarantine.js";

export const LIMITS = {
  maxBody: 12 * 1024 * 1024,       // bytes of one request (same as fbMaxBody in the launcher)
  maxHello: 1024,                  // bytes of a /v1/hello body (empty)
  maxQuestionsBody: 4096,          // bytes of a /v1/rueckfragen body (only report numbers)
  maxQuestionIds: 20,              // report numbers per /v1/rueckfragen request
  maxQuestionsPerReport: 8,        // follow-up questions per report
  maxText: 8000,                   // characters of the message (payload v1, launcher up to 0.8.15)
  maxField: 1000,                  // characters of each of the three fields (payload v2, fbMaxField)
  maxAttachments: 32,
  maxAttachment: 1024 * 1024,      // characters of one text attachment
  maxAttachmentsTotal: 3 * 1024 * 1024,
  maxShot: 5 * 1024 * 1024,        // bytes of the screenshot (decoded)
  perDeviceDay: 10,                // reports per group and device and day
  perGroupDay: 60,                 // reports per group and day
  skewSeconds: 300,                // allowed clock difference
  nonceTtl: 900,                   // seconds a used nonce is remembered (> 2 * skew)
  ridTtl: 7 * 86400,               // seconds a report id per launcher rid is remembered (retries)
  ttlSeconds: 365 * 24 * 3600,     // reports disappear after a year
};

const HEX32 = /^[0-9a-f]{32}$/;
const HEX64 = /^[0-9a-f]{64}$/;
const ID = /^FB-[0-9A-HJKMNP-TV-Z]{4}(?:-[0-9A-HJKMNP-TV-Z]{4}){3}$/;
const KINDS = new Set(["bug", "wish", "other"]);
const NAME = /^[A-Za-z0-9._-]{1,80}$/;
const SHOT_TYPES = new Set(["image/png", "image/jpeg", "image/webp", "image/gif"]);
const ALPHABET = "0123456789ABCDEFGHJKMNPQRSTVWXYZ";
const enc = new TextEncoder();

function json(status, body, extra = {}) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json", "cache-control": "no-store", ...extra },
  });
}
// The same answer for everything that is not a valid, allowed and signed request.
const reject = () => new Response(null, { status: 403, headers: { "cache-control": "no-store" } });

const hex = (buf) => [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, "0")).join("");
const unhex = (s) => new Uint8Array(s.match(/../g).map((h) => parseInt(h, 16)));

async function sha256hex(data) {
  return hex(await crypto.subtle.digest("SHA-256", data));
}

export function canonical(path, group, device, time, nonce, bodyHash) {
  return ["qbfb1", path, group, device, time, nonce, bodyHash].join("\n");
}

async function hmacKey(keyHex) {
  return crypto.subtle.importKey("raw", unhex(keyHex), { name: "HMAC", hash: "SHA-256" }, false, ["sign", "verify"]);
}

export async function sign(keyHex, text) {
  return hex(await crypto.subtle.sign("HMAC", await hmacKey(keyHex), enc.encode(text)));
}

// Constant-time comparison of two strings (via their SHA-256 digests).
async function sameSecret(a, b) {
  const [x, y] = await Promise.all([sha256hex(enc.encode(a)), sha256hex(enc.encode(b))]);
  let d = 0;
  for (let i = 0; i < x.length; i++) d |= x.charCodeAt(i) ^ y.charCodeAt(i);
  return d === 0;
}

// readBody reads the body as a stream and stops at max bytes, with or without Content-Length
// (chunked uploads cannot make the worker buffer more than max). Returns null when too large.
export async function readBody(request, max) {
  const len = request.headers.get("content-length");
  if (len !== null && !(Number(len) <= max)) return null;
  if (!request.body) return new Uint8Array(0);
  const reader = request.body.getReader();
  const chunks = [];
  let n = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    n += value.byteLength;
    if (n > max) {
      try { await reader.cancel(); } catch { /* already closed */ }
      return null;
    }
    chunks.push(value);
  }
  const out = new Uint8Array(n);
  let off = 0;
  for (const c of chunks) { out.set(c, off); off += c.byteLength; }
  return out;
}

// authenticate: the cheap checks first (header format, time window, allow list, blocks), only
// then the body is read (streamed, at most maxBody bytes) and the signature checked.
// Returns {group, device, nonce, body} or null (the caller answers with reject()). Nonces are
// remembered by the Guard (Durable Object) for reports; /v1/hello writes nothing, replaying it
// only repeats "allowed".
async function authenticate(request, env, path, nowMs, maxBody) {
  const h = (k) => request.headers.get(k) || "";
  const group = h("x-qb-group"), device = h("x-qb-device"), time = h("x-qb-time"), nonce = h("x-qb-nonce"), sig = h("x-qb-sig");
  if (!HEX32.test(group) || !HEX32.test(device) || !HEX32.test(nonce) || !HEX64.test(sig) || !/^\d{9,11}$/.test(time)) return null;
  if (Math.abs(Math.floor(nowMs / 1000) - Number(time)) > LIMITS.skewSeconds) return null;
  const len = request.headers.get("content-length");
  if (len !== null && !(Number(len) <= maxBody)) return null;
  const allow = await env.FEEDBACK.get("allow:" + group, "json");
  if (!allow || !HEX64.test(allow.key || "")) return null;
  if (await env.FEEDBACK.get("block:g:" + group) || await env.FEEDBACK.get("block:d:" + device)) return null;
  const body = await readBody(request, maxBody);
  if (body === null) return null;
  const text = canonical(path, group, device, time, nonce, await sha256hex(body));
  const ok = await crypto.subtle.verify("HMAC", await hmacKey(allow.key), unhex(sig), enc.encode(text));
  if (!ok) return null;
  return { group, device, nonce, body, probe: allow.probe === true };
}

// ---------------------------------------------------------------------------------------
// Guard: one Durable Object per group (SQLite storage). It holds the used nonces, the daily
// counters and the report ids per launcher report id (rid). A Durable Object handles one
// request at a time and admit() runs synchronously on SQLite, so check and write are atomic:
// parallel or cross-location replays and races on the counters cannot slip through (KV could
// not promise that: get/put is not atomic and writes need up to 60 s to reach other places).
// ---------------------------------------------------------------------------------------

// GuardCore: the logic over a synchronous store {get(k), set(k, v, exp), sweep(now)}; the
// Durable Object backs it with SQLite, the tests with a Map.
export class GuardCore {
  constructor(store) { this.s = store; }
  // admit: {now (s), nonce, rid, id, counters: [{key, limit}]} ->
  //   {ok: true, id, dup} | {ok: false, reason: "replay" | "rate"}
  // id is the number the worker picked (globally unique, see receive); a known rid keeps its own.
  admit({ now, nonce, rid, id, counters }) {
    const s = this.s;
    s.sweep(now);
    if (s.get("n:" + nonce) !== null) return { ok: false, reason: "replay" };
    s.set("n:" + nonce, "1", now + LIMITS.nonceTtl);
    const known = rid ? s.get("rid:" + rid) : null;
    if (known !== null) return { ok: true, id: known, dup: true }; // a retry of a stored report
    for (const c of counters) if ((Number(s.get("c:" + c.key)) || 0) >= c.limit) return { ok: false, reason: "rate" };
    for (const c of counters) s.set("c:" + c.key, String((Number(s.get("c:" + c.key)) || 0) + 1), now + 2 * 86400);
    if (rid) s.set("rid:" + rid, id, now + LIMITS.ridTtl);
    return { ok: true, id, dup: false };
  }
  // count: {now, key, limit} -> {ok}. One step of a daily counter (quarantine model calls).
  count({ now, key, limit }) {
    const s = this.s;
    s.sweep(now);
    const n = Number(s.get("c:" + key)) || 0;
    if (n >= limit) return { ok: false };
    s.set("c:" + key, String(n + 1), now + 2 * 86400);
    return { ok: true };
  }
}

export class Guard {
  constructor(state) {
    const sql = state.storage.sql;
    sql.exec("CREATE TABLE IF NOT EXISTS kv (k TEXT PRIMARY KEY, v TEXT NOT NULL, exp INTEGER NOT NULL)");
    this.core = new GuardCore({
      get: (k) => { const r = sql.exec("SELECT v FROM kv WHERE k = ?", k).toArray(); return r.length ? r[0].v : null; },
      set: (k, v, exp) => { sql.exec("INSERT OR REPLACE INTO kv (k, v, exp) VALUES (?, ?, ?)", k, v, exp); },
      sweep: (now) => { sql.exec("DELETE FROM kv WHERE exp <= ?", now); },
    });
  }
  async fetch(request) {
    const args = await request.json();
    const r = new URL(request.url).pathname === "/count" ? this.core.count(args) : this.core.admit(args);
    return new Response(JSON.stringify(r), { headers: { "content-type": "application/json" } });
  }
}

// countClassify: the daily limit of model calls, one counter in the Guard object "quarantine"
// (group objects are named by 32 hex digits, so the names never meet). The probe group has its
// own counter and never uses up the limit of real groups.
async function countClassify(env, probe, nowMs) {
  const per = Number(env.CLASSIFY_PER_DAY);
  const limit = probe ? QUARANTINE.probePerDay : (Number.isFinite(per) && per >= 0 ? per : QUARANTINE.perDay);
  const day = new Date(nowMs).toISOString().slice(0, 10);
  const stub = env.GUARD.get(env.GUARD.idFromName("quarantine"));
  const r = await stub.fetch("https://guard/count", { method: "POST", body: JSON.stringify({ now: Math.floor(nowMs / 1000), key: (probe ? "probe:" : "") + day, limit }) });
  return (await r.json()).ok === true;
}

async function admit(env, group, args) {
  const stub = env.GUARD.get(env.GUARD.idFromName(group));
  const r = await stub.fetch("https://guard/admit", { method: "POST", body: JSON.stringify(args) });
  return r.json();
}

// Feedback number: 16 Crockford characters = 80 random bits, "FB-XXXX-XXXX-XXXX-XXXX". It is
// the global KV key (f:<id>), so it must never repeat across groups: 80 bits plus the existence
// check in receive(). ids.next can be replaced by tests to force a collision.
export function newID() {
  const b = crypto.getRandomValues(new Uint8Array(16));
  const c = [...b].map((x) => ALPHABET[x & 31]).join("");
  return "FB-" + c.match(/.{4}/g).join("-");
}
export const ids = { next: newID };

function b64bytes(s) {
  const bin = atob(s);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

// validate: the report a group member sent. Returns {report, shot} or {error, status}.
// Payload v1 (launcher up to 0.8.15): one free "text". Payload v2 (0.8.16): "felder" with exactly
// the three short fields, "text" empty or absent, optionally "antwort" {auf, frage} to a
// follow-up question of the same group.
function validate(r) {
  if (!r || typeof r !== "object" || (r.v !== 1 && r.v !== 2)) return { error: "bad", status: 400 };
  if (!KINDS.has(r.kind)) return { error: "bad kind", status: 400 };
  const str = (v, max) => typeof v === "string" && v.length <= max;
  if (!str(r.addon, 40) || !str(r.launcher, 40) || !str(r.os, 120)) return { error: "bad", status: 400 };
  if (r.rid !== undefined && !(typeof r.rid === "string" && HEX32.test(r.rid))) return { error: "bad", status: 400 };
  let felder = null, antwort = null;
  if (r.v === 2) {
    if (r.text === undefined) r.text = "";
    const f = r.felder;
    if (!f || typeof f !== "object" || Array.isArray(f) || Object.keys(f).sort().join(",") !== [...FELDER].sort().join(",")) return { error: "bad fields", status: 400 };
    for (const k of FELDER) {
      if (typeof f[k] !== "string") return { error: "bad fields", status: 400 };
      if ([...f[k]].length > LIMITS.maxField) return { error: "too large", status: 413 };
    }
    felder = { gemacht: f.gemacht, erwartet: f.erwartet, passiert: f.passiert };
    if (r.antwort !== undefined && r.antwort !== null) {
      const a = r.antwort;
      if (!a || typeof a !== "object" || !ID.test(a.auf || "") || !RUECKFRAGEN.includes(a.frage)) return { error: "bad answer", status: 400 };
      antwort = { auf: a.auf, frage: a.frage };
    }
  } else if (r.felder !== undefined || r.antwort !== undefined) return { error: "bad", status: 400 };
  if (typeof r.text !== "string" || [...r.text].length > LIMITS.maxText) return { error: "too large", status: 413 };
  const atts = r.attachments === undefined ? [] : r.attachments;
  if (!Array.isArray(atts) || atts.length > LIMITS.maxAttachments) return { error: "too large", status: 413 };
  let total = 0;
  for (const a of atts) {
    if (!a || !NAME.test(a.name || "") || typeof a.text !== "string") return { error: "bad attachment", status: 400 };
    if (a.text.length > LIMITS.maxAttachment) return { error: "too large", status: 413 };
    total += a.text.length;
  }
  if (total > LIMITS.maxAttachmentsTotal) return { error: "too large", status: 413 };
  const said = r.text.trim() || (felder && FELDER.some((k) => felder[k].trim()));
  if (!said && !atts.length && !r.shot) return { error: "empty", status: 400 };
  let shot = null;
  if (r.shot !== undefined && r.shot !== null) {
    const s = r.shot;
    if (!s || !NAME.test(s.name || "") || !SHOT_TYPES.has(s.type) || typeof s.data !== "string") return { error: "bad shot", status: 400 };
    if (s.data.length > Math.ceil(LIMITS.maxShot / 3) * 4) return { error: "too large", status: 413 };
    try { shot = { name: s.name, type: s.type, bytes: b64bytes(s.data) }; } catch { return { error: "bad shot", status: 400 }; }
    if (shot.bytes.length > LIMITS.maxShot) return { error: "too large", status: 413 };
  }
  const report = {
    kind: r.kind, addon: r.addon, text: r.text, launcher: r.launcher, os: r.os,
    attachments: atts.map((a) => ({ name: a.name, size: a.text.length, text: a.text })),
  };
  report.v = r.v;
  if (felder) report.felder = felder;
  if (antwort) report.antwort = antwort;
  return { report, shot };
}

// ---------------------------------------------------------------------------------------
// Follow-up questions (stage 2). KV "r:<FB-…>" = {group, fragen: [{frage, version, t,
// beantwortet}]}; set only with ADMIN_TOKEN, ids from the fixed list RUECKFRAGEN, a version only
// by pattern. The launcher asks with its own report numbers (signed like /v1/hello) and gets
// only open questions of its own group, as ids: no free text ever goes from the server to it.
// ---------------------------------------------------------------------------------------

async function questionsFor(request, env, nowMs) {
  const auth = await authenticate(request, env, "/v1/rueckfragen", nowMs, LIMITS.maxQuestionsBody);
  if (!auth) return reject();
  let b;
  try { b = JSON.parse(new TextDecoder().decode(auth.body)); } catch { return json(400, { error: "bad json" }); }
  const ids = b && Array.isArray(b.ids) ? b.ids : null;
  if (!ids || ids.length > LIMITS.maxQuestionIds || !ids.every((x) => typeof x === "string" && ID.test(x))) return json(400, { error: "bad" });
  const items = [];
  for (const id of [...new Set(ids)]) {
    const r = await env.FEEDBACK.get("r:" + id, "json");
    if (!r || r.group !== auth.group) continue; // a number of another group looks like one without questions
    const open = (r.fragen || []).filter((q) => !q.beantwortet && RUECKFRAGEN.includes(q.frage))
      .map((q) => ({ frage: q.frage, version: typeof q.version === "string" && VERSION.test(q.version) ? q.version : null }));
    if (open.length) items.push({ id, fragen: open });
  }
  return json(200, { items });
}

// askedOf: the question record when this group was asked this question about that report
// (an answer to anything else is refused), else null.
async function askedOf(env, group, antwort) {
  const r = await env.FEEDBACK.get("r:" + antwort.auf, "json");
  return r && r.group === group && (r.fragen || []).some((x) => x.frage === antwort.frage) ? r : null;
}

// markAnswered: the answer marks the open question answered (keeps the record's lifetime).
async function markAnswered(env, r, antwort, id) {
  const q = r.fragen.find((x) => x.frage === antwort.frage && !x.beantwortet);
  if (!q) return;
  q.beantwortet = id;
  await env.FEEDBACK.put("r:" + antwort.auf, JSON.stringify(r), { expirationTtl: r.ttl || LIMITS.ttlSeconds });
}

async function receive(request, env, nowMs) {
  const auth = await authenticate(request, env, "/v1/feedback", nowMs, LIMITS.maxBody);
  if (!auth) return reject();
  let body;
  try { body = JSON.parse(new TextDecoder().decode(auth.body)); } catch { return json(400, { error: "bad json" }); }
  const v = validate(body);
  if (v.error) return json(v.status, { error: v.error });
  const asked = v.report.antwort ? await askedOf(env, auth.group, v.report.antwort) : null;
  if (v.report.antwort && !asked) return json(400, { error: "bad answer" });
  const day = new Date(nowMs).toISOString().slice(0, 10);
  const t = Math.floor(nowMs / 1000);
  // A number not used by any report of any group (80 bits make a repeat practically impossible;
  // the check makes sure an existing report is never overwritten).
  let fresh = null;
  for (let i = 0; i < 8 && fresh === null; i++) {
    const c = ids.next();
    if (await env.FEEDBACK.get("f:" + c) === null) fresh = c;
  }
  if (fresh === null) return json(503, { error: "retry" });
  const g = await admit(env, auth.group, {
    now: t, nonce: auth.nonce, rid: body.rid || "", id: fresh,
    counters: [{ key: `${day}`, limit: LIMITS.perGroupDay }, { key: `${day}:${auth.device}`, limit: LIMITS.perDeviceDay }],
  });
  if (!g.ok && g.reason === "replay") return reject();
  if (!g.ok) return json(429, { error: "rate" });
  const id = g.id;
  // A retry of a report that is already stored (same rid) gets the same number, stored once.
  if (g.dup) {
    const old = await env.FEEDBACK.get("f:" + id, "json");
    if (old !== null) return old.group === auth.group ? json(200, { id }) : json(503, { error: "retry" });
  }
  const rec = { id, t, group: auth.group, device: auth.device, ...v.report };
  // Reports of the probe group (daily guard probe) clean themselves up after a day.
  const ttl = auth.probe ? QUARANTINE.probeTtl : LIMITS.ttlSeconds;
  if (auth.probe) rec.probe = true;
  if (v.shot) {
    rec.shot = { name: v.shot.name, type: v.shot.type, size: v.shot.bytes.length };
    await env.FEEDBACK.put("s:" + id, v.shot.bytes, { expirationTtl: ttl, metadata: { type: v.shot.type } });
  }
  await env.FEEDBACK.put("f:" + id, JSON.stringify(rec), {
    expirationTtl: ttl, metadata: { t, kind: rec.kind, addon: rec.addon, ...(auth.probe ? { probe: true } : {}) },
  });
  if (asked) await markAnswered(env, asked, rec.antwort, id);
  return json(200, { id });
}

// Two roles, two Worker secrets: READ_TOKEN only reads the quarantine view (GET
// /v1/admin/quarantine…, for the support bot); ADMIN_TOKEN reads raw reports, allows, removes and
// blocks. A raw read with READ_TOKEN gets the bare 403.
// A secret that is missing, shorter than 16 characters or equal to the other one closes its role.
async function holds(request, env, role) {
  const auth = request.headers.get("authorization") || "";
  const read = env.READ_TOKEN || "", adm = env.ADMIN_TOKEN || "";
  const tok = role === "read" ? read : adm;
  if (tok.length < 16 || read === adm || !auth.startsWith("Bearer ")) return false;
  return sameSecret(auth.slice(7), tok);
}

async function admin(request, env, parts, url, nowMs) {
  const role = parts[2] === "quarantine" ? "read" : "admin";
  if (!(await holds(request, env, role))) return reject();
  const kv = env.FEEDBACK, m = request.method;
  if (parts[2] === "quarantine") {
    if (m !== "GET") return json(405, { error: "method" });
    if (parts.length === 3) {
      const res = await kv.list({ prefix: "f:", cursor: url.searchParams.get("cursor") || undefined, limit: 1000 });
      // Only fixed values from the metadata: the sender's free "addon" field stays out.
      const items = res.keys.map((k) => {
        const md = k.metadata || {};
        return { id: k.name.slice(2), t: Number.isInteger(md.t) ? md.t : null, kind: KINDS.has(md.kind) ? md.kind : null, probe: md.probe === true };
      }).sort((a, b) => (b.t || 0) - (a.t || 0));
      return json(200, { items, cursor: res.list_complete ? null : res.cursor });
    }
    const id = parts[3];
    if (parts.length !== 4 || !ID.test(id)) return json(404, { error: "not found" });
    const cached = await kv.get("q:" + id);
    if (cached) return new Response(cached, { headers: { "content-type": "application/json", "cache-control": "no-store" } });
    const rec = await kv.get("f:" + id, "json");
    if (!rec) return json(404, { error: "not found" });
    const { view, cache } = await quarantineView(env, rec, () => countClassify(env, rec.probe === true, nowMs));
    const body = JSON.stringify(view);
    if (cache) await kv.put("q:" + id, body, { expirationTtl: rec.probe === true ? QUARANTINE.probeTtl : LIMITS.ttlSeconds });
    return new Response(body, { headers: { "content-type": "application/json", "cache-control": "no-store" } });
  }
  if (parts[2] === "feedback") {
    if (m !== "GET") return json(405, { error: "method" });
    if (parts.length === 3) {
      const res = await kv.list({ prefix: "f:", cursor: url.searchParams.get("cursor") || undefined, limit: 1000 });
      const items = res.keys.map((k) => ({ id: k.name.slice(2), ...(k.metadata || {}) })).sort((a, b) => (b.t || 0) - (a.t || 0));
      return json(200, { items, cursor: res.list_complete ? null : res.cursor });
    }
    const id = parts[3];
    if (!ID.test(id)) return json(404, { error: "not found" });
    if (parts.length === 4) {
      const rec = await kv.get("f:" + id);
      return rec ? new Response(rec, { headers: { "content-type": "application/json", "cache-control": "no-store" } }) : json(404, { error: "not found" });
    }
    if (parts.length === 5 && parts[4] === "shot") {
      const r = await kv.getWithMetadata("s:" + id, "arrayBuffer");
      if (!r || !r.value) return json(404, { error: "not found" });
      return new Response(r.value, { headers: { "content-type": (r.metadata && r.metadata.type) || "application/octet-stream", "cache-control": "no-store" } });
    }
    return json(404, { error: "not found" });
  }
  if (parts[2] === "allow") {
    if (m === "POST" && parts.length === 3) {
      let b; try { b = await request.json(); } catch { return json(400, { error: "bad json" }); }
      if (!HEX32.test(b.group || "") || !HEX64.test(b.key || "")) return json(400, { error: "bad" });
      await kv.put("allow:" + b.group, JSON.stringify({ key: b.key, note: String(b.note || "").slice(0, 80), ...(b.probe === true ? { probe: true } : {}) }));
      return json(200, { ok: true });
    }
    if (m === "DELETE" && parts.length === 4 && HEX32.test(parts[3])) {
      await kv.delete("allow:" + parts[3]);
      return json(200, { ok: true });
    }
    return json(405, { error: "method" });
  }
  // Follow-up questions: ids from the fixed list only, "geloest" with a version by pattern.
  if (parts[2] === "rueckfrage") {
    if (m === "POST" && parts.length === 3) {
      let b; try { b = await request.json(); } catch { return json(400, { error: "bad json" }); }
      if (!b || !ID.test(b.id || "") || !RUECKFRAGEN.includes(b.frage)) return json(400, { error: "bad" });
      const version = b.version === undefined || b.version === null ? null : b.version;
      if (version !== null && !(typeof version === "string" && version.length <= 20 && VERSION.test(version))) return json(400, { error: "bad version" });
      if ((b.frage === "geloest") !== (version !== null)) return json(400, { error: "version only and always with geloest" });
      const meta = await kv.getWithMetadata("f:" + b.id);
      const rec = meta && meta.value ? JSON.parse(meta.value) : null;
      if (!rec) return json(404, { error: "not found" });
      const ttl = rec.probe === true ? QUARANTINE.probeTtl : LIMITS.ttlSeconds;
      const r = (await kv.get("r:" + b.id, "json")) || { group: rec.group, ttl, fragen: [] };
      if (!r.fragen.some((q) => q.frage === b.frage && q.version === version && !q.beantwortet)) {
        if (r.fragen.length >= LIMITS.maxQuestionsPerReport) return json(400, { error: "too many questions" });
        r.fragen.push({ frage: b.frage, version, t: Math.floor(nowMs / 1000), beantwortet: null });
      }
      await kv.put("r:" + b.id, JSON.stringify(r), { expirationTtl: ttl });
      return json(200, { ok: true, fragen: r.fragen });
    }
    if (parts.length === 4 && ID.test(parts[3])) {
      if (m === "GET") {
        const r = await kv.get("r:" + parts[3], "json");
        return json(200, { id: parts[3], fragen: r ? r.fragen : [] });
      }
      if (m === "DELETE") { await kv.delete("r:" + parts[3]); return json(200, { ok: true }); }
    }
    return json(405, { error: "method" });
  }
  if (parts[2] === "block" && m === "POST" && parts.length === 3) {
    let b; try { b = await request.json(); } catch { return json(400, { error: "bad json" }); }
    if (!["group", "device"].includes(b.kind) || !HEX32.test(b.id || "")) return json(400, { error: "bad" });
    const key = `block:${b.kind[0]}:${b.id}`;
    if (b.on === false) await kv.delete(key); else await kv.put(key, "1");
    return json(200, { ok: true, blocked: b.on !== false });
  }
  return json(404, { error: "not found" });
}

export async function handle(request, env, nowMs = Date.now()) {
  const url = new URL(request.url);
  const parts = url.pathname.split("/").filter(Boolean);
  if (parts.length === 1 && parts[0] === "health") return json(200, { ok: true });
  if (parts[0] !== "v1") return reject();
  if (parts[1] === "admin") return admin(request, env, parts, url, nowMs);
  if (request.method !== "POST" || parts.length !== 2) return reject();
  if (parts[1] === "hello") {
    return (await authenticate(request, env, "/v1/hello", nowMs, LIMITS.maxHello)) ? new Response(null, { status: 204 }) : reject();
  }
  if (parts[1] === "feedback") return receive(request, env, nowMs);
  if (parts[1] === "rueckfragen") return questionsFor(request, env, nowMs);
  return reject();
}

export default {
  async fetch(request, env) {
    try { return await handle(request, env); }
    catch (e) { return json(500, { error: "internal" }); } // no request data in logs
  },
};
