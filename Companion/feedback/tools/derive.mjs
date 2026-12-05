// Same derivation as the launcher (Companion/app/feedback.go): group code -> feedback group id
// and HMAC key. Used by allow-group.mjs and the tests. Node 18+.
import { webcrypto } from "node:crypto";

const subtle = (globalThis.crypto && globalThis.crypto.subtle) || webcrypto.subtle;
const ALPHABET = "0123456789ABCDEFGHJKMNPQRSTVWXYZ";
const SALT = new TextEncoder().encode("GruppenStand/sync/v1");

// parseGroupCode mirrors ParseGroupCode in Companion/app/crypto.go.
export function parseGroupCode(code) {
  let s = String(code).trim().toUpperCase().replace(/[-\s_]/g, "");
  if (s.length === 34 && s.startsWith("GS")) s = s.slice(2);
  if (s.length !== 32) throw new Error("group code has the wrong length");
  let bits = 0n, n = 0n;
  const out = [];
  for (let c of s) {
    if (c === "O") c = "0";
    if (c === "I" || c === "L") c = "1";
    const i = ALPHABET.indexOf(c);
    if (i < 0) throw new Error("invalid character in group code");
    bits = (bits << 5n) | BigInt(i);
    n += 5n;
    if (n >= 8n) { out.push(Number((bits >> (n - 8n)) & 255n)); n -= 8n; }
  }
  return new Uint8Array(out);
}

async function hkdf(secret, info) {
  const key = await subtle.importKey("raw", secret, "HKDF", false, ["deriveBits"]);
  const bits = await subtle.deriveBits({ name: "HKDF", hash: "SHA-256", salt: SALT, info: new TextEncoder().encode(info) }, key, 256);
  return Buffer.from(bits).toString("hex");
}

export async function deriveFeedback(code) {
  const secret = parseGroupCode(code);
  return { group: (await hkdf(secret, "feedback-id")).slice(0, 32), key: await hkdf(secret, "feedback") };
}
