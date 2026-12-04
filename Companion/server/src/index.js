// gruppenstand-sync: tiny mailbox for the GruppenStand companion app.
//
// The server only stores opaque, end-to-end encrypted blobs. It never sees character names,
// quests or the group code:
//   - group id  = HKDF(group code, "id")   -> 32 hex chars, used in the URL
//   - char id   = HMAC(HKDF(code, "char"), character name) -> 32 hex chars
//   - ct        = AES-256-GCM(HKDF(code, "enc"), snapshot), AAD binds group, char and version
// The only plaintext is the version counter (needed for "keep the higher version").
//
//   GET /g/<gid>             -> {chars: {<cid>: {v, ct, t}}, now}
//   PUT /g/<gid>/<cid>       body {v, ct} -> {stored: bool, v: version now on the server}
//
// One KV key per group ("g:<gid>"). Writes only happen when a version is really newer, so
// polling and re-uploads cost KV reads only.

export const LIMITS = {
  maxCt: 64 * 1024,          // base64 chars of one encrypted snapshot
  maxBody: 70 * 1024,        // bytes of one PUT body
  maxChars: 40,              // characters per group
  writesPerHour: 60,         // accepted writes per group and hour (stored in the record)
  putsPerHour: 240,          // PUT attempts per group and hour (per isolate, best effort)
  getsPer10Min: 60,          // GETs per group and 10 minutes (per isolate, best effort)
  ttlSeconds: 180 * 24 * 3600, // a group without writes disappears after 180 days
};

const ID = /^[0-9a-f]{32}$/;
const B64 = /^[A-Za-z0-9+/]+={0,2}$/;

// Best-effort in-memory limiter (per isolate). Keeps KV free of counter writes.
const hits = new Map();
export function resetMemoryLimits() { hits.clear(); }
function allow(key, limit, windowMs, now) {
  const list = (hits.get(key) || []).filter((t) => now - t < windowMs);
  if (list.length >= limit) { hits.set(key, list); return false; }
  list.push(now);
  hits.set(key, list);
  if (hits.size > 5000) hits.delete(hits.keys().next().value);
  return true;
}

function json(status, body, extra = {}) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json", "cache-control": "no-store", ...extra },
  });
}

async function load(env, gid) {
  const rec = await env.STATE.get("g:" + gid, "json");
  return rec && typeof rec === "object" ? rec : { c: {}, w: [] };
}

export async function handle(request, env, nowMs = Date.now()) {
  const url = new URL(request.url);
  const parts = url.pathname.split("/").filter(Boolean);
  if (parts.length === 1 && parts[0] === "health") return json(200, { ok: true });
  if (parts[0] !== "g" || !ID.test(parts[1] || "")) return json(404, { error: "not found" });
  const gid = parts[1];

  if (request.method === "GET" && parts.length === 2) {
    if (!allow("g" + gid, LIMITS.getsPer10Min, 600e3, nowMs)) return json(429, { error: "rate" }, { "retry-after": "120" });
    const rec = await load(env, gid);
    return json(200, { chars: rec.c || {}, now: Math.floor(nowMs / 1000) });
  }

  if (request.method === "PUT" && parts.length === 3 && ID.test(parts[2])) {
    const cid = parts[2];
    if (!allow("p" + gid, LIMITS.putsPerHour, 3600e3, nowMs)) return json(429, { error: "rate" }, { "retry-after": "300" });
    const len = Number(request.headers.get("content-length") || 0);
    if (len > LIMITS.maxBody) return json(413, { error: "too large" });
    const text = await request.text();
    if (text.length > LIMITS.maxBody) return json(413, { error: "too large" });
    let body;
    try { body = JSON.parse(text); } catch { return json(400, { error: "bad json" }); }
    const v = body && body.v, ct = body && body.ct;
    if (!Number.isInteger(v) || v < 1 || v > 2 ** 31) return json(400, { error: "bad version" });
    if (typeof ct !== "string" || ct.length < 40 || !B64.test(ct)) return json(400, { error: "bad ct" });
    if (ct.length > LIMITS.maxCt) return json(413, { error: "too large" });

    const rec = await load(env, gid);
    rec.c = rec.c || {};
    const cur = rec.c[cid];
    // Only the owner raises the version; the server keeps the higher one.
    if (cur && cur.v >= v) return json(200, { stored: false, v: cur.v });
    if (!cur && Object.keys(rec.c).length >= LIMITS.maxChars) return json(413, { error: "too many characters" });
    const sec = Math.floor(nowMs / 1000);
    rec.w = (rec.w || []).filter((t) => sec - t < 3600);
    if (rec.w.length >= LIMITS.writesPerHour) return json(429, { error: "rate" }, { "retry-after": "600" });
    rec.w.push(sec);
    rec.c[cid] = { v, ct, t: sec };
    await env.STATE.put("g:" + gid, JSON.stringify(rec), { expirationTtl: LIMITS.ttlSeconds });
    return json(200, { stored: true, v });
  }
  return json(405, { error: "method" });
}

export default {
  async fetch(request, env) {
    try { return await handle(request, env); }
    catch (e) { return json(500, { error: "internal" }); }
  },
};
