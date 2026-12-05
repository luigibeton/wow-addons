// questbond-feedback: receives "Feedback senden" reports from the Questbond Launcher.
//
// Only members of an allowed group can send. Every request is signed by the launcher:
//   group id  = HKDF(group code, "feedback-id")[:16] as hex   (header x-qb-group)
//   key       = HKDF(group code, "feedback")                   (never sent)
//   x-qb-sig  = HMAC-SHA256(key, "qbfb1\n" + path + "\n" + group + "\n" + device + "\n" +
//                           time + "\n" + nonce + "\n" + sha256hex(body))
// The worker knows the key only for groups on its allow list (KV "allow:<group>" =
// {"key": "<hex>"}); a valid code alone is not enough, anyone can create a new code. The
// group code itself is never stored here. Time window +-5 minutes, every nonce only once
// (KV with TTL). Whatever fails before the signature is checked gets the same bare 403.
//
//   POST /v1/hello      signed, empty body   -> 204 (group allowed, not blocked) | 403
//   POST /v1/feedback   signed, JSON report  -> {id: "FB-XXXXXX"}
// Owner only (Authorization: Bearer <READ_TOKEN>, a Worker secret):
//   GET    /v1/admin/feedback[?cursor=]       -> {items: [{id, t, kind, addon}], cursor}
//   GET    /v1/admin/feedback/<id>            -> the stored report
//   GET    /v1/admin/feedback/<id>/shot       -> the screenshot bytes
//   POST   /v1/admin/allow  {group, key, note} -> allow a group
//   DELETE /v1/admin/allow/<group>            -> remove a group
//   POST   /v1/admin/block  {kind: "group"|"device", id, on} -> block / unblock
//
// No AI, no processing: reports are stored as data. Text and attachments live in KV
// ("f:<id>"), the screenshot as bytes in KV ("s:<id>").

export const LIMITS = {
  maxBody: 8 * 1024 * 1024,        // bytes of one request
  maxText: 8000,                   // characters of the message
  maxAttachments: 16,
  maxAttachment: 1024 * 1024,      // characters of one text attachment
  maxAttachmentsTotal: 3 * 1024 * 1024,
  maxShot: 5 * 1024 * 1024,        // bytes of the screenshot (decoded)
  perDeviceDay: 10,                // reports per group and device and day
  perGroupDay: 60,                 // reports per group and day
  skewSeconds: 300,                // allowed clock difference
  nonceTtl: 900,                   // seconds a used nonce is remembered (> 2 * skew)
  ttlSeconds: 365 * 24 * 3600,     // reports disappear after a year
};

const HEX32 = /^[0-9a-f]{32}$/;
const HEX64 = /^[0-9a-f]{64}$/;
const ID = /^FB-[0-9A-HJKMNP-TV-Z]{6}$/;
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

async function readBody(request, max) {
  const len = Number(request.headers.get("content-length") || 0);
  if (len > max) return null;
  const buf = await request.arrayBuffer();
  return buf.byteLength > max ? null : buf;
}

// authenticate: checks headers, time, allow list, blocks, signature and nonce.
// Returns {group, device, body} or null (the caller answers with reject()). once: remember the
// nonce (reports); /v1/hello writes nothing, replaying it only repeats "allowed".
async function authenticate(request, env, path, nowMs, once = true) {
  const h = (k) => request.headers.get(k) || "";
  const group = h("x-qb-group"), device = h("x-qb-device"), time = h("x-qb-time"), nonce = h("x-qb-nonce"), sig = h("x-qb-sig");
  if (!HEX32.test(group) || !HEX32.test(device) || !HEX32.test(nonce) || !HEX64.test(sig) || !/^\d{9,11}$/.test(time)) return null;
  if (Math.abs(Math.floor(nowMs / 1000) - Number(time)) > LIMITS.skewSeconds) return null;
  const body = await readBody(request, LIMITS.maxBody);
  if (body === null) return null;
  const allow = await env.FEEDBACK.get("allow:" + group, "json");
  if (!allow || !HEX64.test(allow.key || "")) return null;
  if (await env.FEEDBACK.get("block:g:" + group) || await env.FEEDBACK.get("block:d:" + device)) return null;
  const text = canonical(path, group, device, time, nonce, await sha256hex(body));
  const ok = await crypto.subtle.verify("HMAC", await hmacKey(allow.key), unhex(sig), enc.encode(text));
  if (!ok) return null;
  if (once) {
    const nkey = "n:" + group + ":" + nonce;
    if (await env.FEEDBACK.get(nkey)) return null; // replay
    await env.FEEDBACK.put(nkey, "1", { expirationTtl: LIMITS.nonceTtl });
  }
  return { group, device, body };
}

function newID() {
  const b = crypto.getRandomValues(new Uint8Array(6));
  return "FB-" + [...b].map((x) => ALPHABET[x & 31]).join("");
}

function b64bytes(s) {
  const bin = atob(s);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

// validate: the report a group member sent. Returns {report, shot} or {error, status}.
function validate(r) {
  if (!r || typeof r !== "object" || r.v !== 1) return { error: "bad", status: 400 };
  if (!KINDS.has(r.kind)) return { error: "bad kind", status: 400 };
  const str = (v, max) => typeof v === "string" && v.length <= max;
  if (!str(r.addon, 40) || !str(r.launcher, 40) || !str(r.os, 120)) return { error: "bad", status: 400 };
  if (!str(r.text, LIMITS.maxText)) return { error: "too large", status: 413 };
  const atts = r.attachments === undefined ? [] : r.attachments;
  if (!Array.isArray(atts) || atts.length > LIMITS.maxAttachments) return { error: "too large", status: 413 };
  let total = 0;
  for (const a of atts) {
    if (!a || !NAME.test(a.name || "") || typeof a.text !== "string") return { error: "bad attachment", status: 400 };
    if (a.text.length > LIMITS.maxAttachment) return { error: "too large", status: 413 };
    total += a.text.length;
  }
  if (total > LIMITS.maxAttachmentsTotal) return { error: "too large", status: 413 };
  if (!r.text.trim() && !atts.length && !r.shot) return { error: "empty", status: 400 };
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
  return { report, shot };
}

async function bump(env, key, limit) {
  const n = Number(await env.FEEDBACK.get(key)) || 0;
  if (n >= limit) return false;
  await env.FEEDBACK.put(key, String(n + 1), { expirationTtl: 2 * 86400 });
  return true;
}

async function receive(request, env, nowMs) {
  const auth = await authenticate(request, env, "/v1/feedback", nowMs);
  if (!auth) return reject();
  let body;
  try { body = JSON.parse(new TextDecoder().decode(auth.body)); } catch { return json(400, { error: "bad json" }); }
  const v = validate(body);
  if (v.error) return json(v.status, { error: v.error });
  const day = new Date(nowMs).toISOString().slice(0, 10);
  if (!(await bump(env, `r:${auth.group}:${day}`, LIMITS.perGroupDay))) return json(429, { error: "rate" });
  if (!(await bump(env, `r:${auth.group}:${auth.device}:${day}`, LIMITS.perDeviceDay))) return json(429, { error: "rate" });
  let id = newID();
  for (let i = 0; i < 5 && await env.FEEDBACK.get("f:" + id); i++) id = newID();
  const t = Math.floor(nowMs / 1000);
  const rec = { id, t, group: auth.group, device: auth.device, ...v.report };
  if (v.shot) {
    rec.shot = { name: v.shot.name, type: v.shot.type, size: v.shot.bytes.length };
    await env.FEEDBACK.put("s:" + id, v.shot.bytes, { expirationTtl: LIMITS.ttlSeconds, metadata: { type: v.shot.type } });
  }
  await env.FEEDBACK.put("f:" + id, JSON.stringify(rec), {
    expirationTtl: LIMITS.ttlSeconds, metadata: { t, kind: rec.kind, addon: rec.addon },
  });
  return json(200, { id });
}

async function admin(request, env, parts, url) {
  const auth = request.headers.get("authorization") || "";
  const tok = env.READ_TOKEN || "";
  if (tok.length < 16 || !auth.startsWith("Bearer ") || !(await sameSecret(auth.slice(7), tok))) return reject();
  const kv = env.FEEDBACK, m = request.method;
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
      await kv.put("allow:" + b.group, JSON.stringify({ key: b.key, note: String(b.note || "").slice(0, 80) }));
      return json(200, { ok: true });
    }
    if (m === "DELETE" && parts.length === 4 && HEX32.test(parts[3])) {
      await kv.delete("allow:" + parts[3]);
      return json(200, { ok: true });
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
  if (parts[1] === "admin") return admin(request, env, parts, url);
  if (request.method !== "POST" || parts.length !== 2) return reject();
  if (parts[1] === "hello") {
    return (await authenticate(request, env, "/v1/hello", nowMs, false)) ? new Response(null, { status: 204 }) : reject();
  }
  if (parts[1] === "feedback") return receive(request, env, nowMs);
  return reject();
}

export default {
  async fetch(request, env) {
    try { return await handle(request, env); }
    catch (e) { return json(500, { error: "internal" }); } // no request data in logs
  },
};
