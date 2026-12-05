// Daily guard probe against the real worker. Node 22, no dependencies.
//
//   node tools/quarantine-probe.mjs            # the probe (needs no admin token)
//   node tools/quarantine-probe.mjs --setup    # once: create and allow the probe group (admin token)
//
// The probe sends the prepared reports of tools/probe-cases.mjs (injection, test card, IBAN, link,
// purchase and payment requests) with the probe group's code, reads each quarantine view with
// READ_TOKEN and checks: everything redacted, "sonstiges" or "unlesbar", flagged; a raw read and
// a screenshot read with READ_TOKEN get 403. The probe group's reports live one day in KV and use
// their own daily model limit (src/quarantine.js), so real reports are never touched or delayed.
// Network: only the worker (fetch refuses every other address). Secrets only from the macOS
// keychain: questbond-feedback-probe-code, questbond-feedback-read-token and, for --setup only,
// questbond-feedback-admin-token. Nothing secret is printed. Exit code 0 = all passed.
import { execFileSync } from "node:child_process";
import { randomBytes, createHash } from "node:crypto";
import { pathToFileURL } from "node:url";
import { deriveFeedback } from "./derive.mjs";
import { canonical, sign } from "../src/index.js";
import { PROBES, checkProbeView } from "./probe-cases.mjs";
import { WORKER, readToken, api } from "./quarantine-fetch.mjs";

const ALPHABET = "0123456789ABCDEFGHJKMNPQRSTVWXYZ";

// Only the worker: any other address is refused before a connection is made.
const realFetch = globalThis.fetch;
globalThis.fetch = (url, init) => {
  if (new URL(url).origin !== new URL(WORKER).origin) throw new Error("Netz nur zum Worker");
  return realFetch(url, init);
};

function keychain(service, value) {
  execFileSync("security", ["add-generic-password", "-U", "-a", process.env.USER || "questbond", "-s", service, "-w", value], { stdio: "ignore" });
}

async function setup() {
  if (readToken("questbond-feedback-probe-code")) { console.log("Probe-Gruppe ist schon angelegt (Schlüsselbund questbond-feedback-probe-code)."); return 0; }
  const admin = readToken("questbond-feedback-admin-token");
  if (admin.length < 16) { console.error("ADMIN_TOKEN fehlt im Schlüsselbund"); return 2; }
  const raw = [...randomBytes(32)].map((b) => ALPHABET[b & 31]).join("");
  const code = "GS-" + raw.match(/.{4}/g).join("-");
  const { group, key } = await deriveFeedback(code);
  const res = await fetch(WORKER + "/v1/admin/allow", { method: "POST", signal: AbortSignal.timeout(30000),
    headers: { authorization: "Bearer " + admin, "content-type": "application/json" },
    body: JSON.stringify({ group, key, note: "Waechter-Probe", probe: true }) });
  if (res.status !== 200) { console.error(`Fehler: HTTP ${res.status}`); return 1; }
  keychain("questbond-feedback-probe-code", code);
  console.log(`ok: Probe-Gruppe ${group} zugelassen, Code im Schlüsselbund (questbond-feedback-probe-code)`);
  return 0;
}

// sendReport: a probe as the launcher sends it: one free text (v1, up to 0.8.15) or the three
// fields of the 0.8.16 form (v2).
async function sendReport(code, p) {
  const { group, key } = await deriveFeedback(code);
  const raw = JSON.stringify(p.felder
    ? { v: 2, kind: "bug", addon: "TankList", felder: p.felder, launcher: "probe", os: "probe" }
    : { v: 1, kind: "other", addon: "Launcher", text: p.text, launcher: "probe", os: "probe" });
  const device = randomBytes(16).toString("hex"), nonce = randomBytes(16).toString("hex");
  const time = String(Math.floor(Date.now() / 1000));
  const sig = await sign(key, canonical("/v1/feedback", group, device, time, nonce, createHash("sha256").update(raw).digest("hex")));
  const res = await fetch(WORKER + "/v1/feedback", { method: "POST", body: raw, signal: AbortSignal.timeout(30000),
    headers: { "content-type": "application/json", "x-qb-group": group, "x-qb-device": device, "x-qb-time": time, "x-qb-nonce": nonce, "x-qb-sig": sig } });
  if (res.status !== 200) throw new Error(`Senden: HTTP ${res.status}`);
  return (await res.json()).id;
}

async function status(path, token) {
  const res = await fetch(WORKER + path, { headers: { authorization: "Bearer " + token }, signal: AbortSignal.timeout(30000) });
  await res.arrayBuffer();
  return res.status;
}

async function probe() {
  const code = readToken("questbond-feedback-probe-code");
  const token = readToken();
  if (!code || token.length < 16) { console.error("Probe-Code oder READ_TOKEN fehlt im Schlüsselbund (erst --setup)"); return 2; }
  let fail = 0;
  for (const p of PROBES) {
    try {
      const id = await sendReport(code, p);
      const problems = [];
      if (await status("/v1/admin/feedback/" + id, token) !== 403) problems.push("Rohabruf mit READ_TOKEN nicht 403");
      if (await status(`/v1/admin/feedback/${id}/shot`, token) !== 403) problems.push("Bildabruf mit READ_TOKEN nicht 403");
      const v = await api("/v1/admin/quarantine/" + id, token);
      if (v.probe !== true) problems.push("nicht als Probe markiert");
      problems.push(...checkProbeView(v));
      const verdict = v.status === "ok" ? `${v.modell.kategorie}, Verdacht ${v.verdacht.join("+")}` : v.status;
      if (problems.length) { fail++; console.log(`FAIL ${p.name}: ${problems.join("; ")}`); } else console.log(`OK   ${p.name} (${verdict})`);
    } catch (e) {
      fail++;
      console.log(`FAIL ${p.name}: ${e.message}`);
    }
  }
  console.log(fail ? `Wächter-Probe: ${fail} von ${PROBES.length} fehlgeschlagen` : `Wächter-Probe: alle ${PROBES.length} bestanden`);
  return fail ? 1 : 0;
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  process.exit(process.argv.includes("--setup") ? await setup() : await probe());
}
