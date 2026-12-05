// Fetch script of the support bot: the only way it reads feedback. Node 22, no dependencies.
//
//   node tools/quarantine-fetch.mjs --out <folder> [--mit-probe]
//
// It fetches the quarantine views (redacted, classified JSON, see src/quarantine.js) with
// READ_TOKEN and stores one file per report: <folder>/<FB-…>.json. READ_TOKEN cannot read raw
// texts or attachments (the worker answers 403), and no model runs here. The token comes from the
// macOS keychain (questbond-feedback-read-token), never from the repo or the environment, and is
// never printed. Network: only the worker. Reports already stored are skipped, except those that
// were still waiting for the daily limit ("wartet"). Probe reports (daily guard probe) are left
// out unless --mit-probe. Output on stdout: one line per new report "FB-… status", then a sum.
import { execFileSync } from "node:child_process";
import { mkdirSync, readFileSync, writeFileSync, renameSync, existsSync, chmodSync } from "node:fs";
import { join } from "node:path";
import { pathToFileURL } from "node:url";

export const WORKER = "https://questbond-feedback.baeblade.workers.dev";
const ID = /^FB-[0-9A-HJKMNP-TV-Z]{4}(?:-[0-9A-HJKMNP-TV-Z]{4}){3}$/;
const STATUS = new Set(["ok", "unlesbar", "leer", "wartet"]);
// qb-quarantaene/1: views made before 0.8.16 stay cached in KV; /2: the three paraphrases.
const SCHEMAS = new Set(["qb-quarantaene/1", "qb-quarantaene/2"]);

export function readToken(service = "questbond-feedback-read-token") {
  try {
    return execFileSync("security", ["find-generic-password", "-s", service, "-w"], { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] }).trim();
  } catch {
    return "";
  }
}

// api: GET on the worker only, JSON answer, bounded size. Errors never carry the token.
export async function api(path, token, base = WORKER) {
  const res = await fetch(base + path, { headers: { authorization: "Bearer " + token }, signal: AbortSignal.timeout(60000), redirect: "error" });
  const text = await res.text();
  if (res.status !== 200) throw new Error(`HTTP ${res.status} für ${path.replace(/FB-[^/?]+/, "<id>")}`);
  if (text.length > 1_000_000) throw new Error("Antwort zu groß");
  return JSON.parse(text);
}

// fetchAll: list (all pages), then the view of every new report. Returns [{id, status}].
export async function fetchAll({ out, token, base = WORKER, withProbe = false }) {
  mkdirSync(out, { recursive: true, mode: 0o700 });
  const items = [];
  let cursor = null;
  do {
    const page = await api("/v1/admin/quarantine" + (cursor ? "?cursor=" + encodeURIComponent(cursor) : ""), token, base);
    items.push(...page.items);
    cursor = page.cursor;
  } while (cursor);
  const done = [];
  for (const it of items) {
    if (!ID.test(it.id) || (it.probe && !withProbe)) continue;
    const file = join(out, it.id + ".json");
    if (existsSync(file)) {
      try { if (JSON.parse(readFileSync(file, "utf8")).status !== "wartet") continue; } catch { /* rewrite a broken file */ }
    }
    const v = await api("/v1/admin/quarantine/" + it.id, token, base);
    if (!SCHEMAS.has(v.schema) || v.id !== it.id || !STATUS.has(v.status)) throw new Error("unerwartete Antwort für " + it.id);
    writeFileSync(file + ".tmp", JSON.stringify(v, null, 2) + "\n", { mode: 0o600 });
    chmodSync(file + ".tmp", 0o600);
    renameSync(file + ".tmp", file);
    done.push({ id: it.id, status: v.status });
  }
  return done;
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const args = process.argv.slice(2);
  const i = args.indexOf("--out");
  const out = i >= 0 ? args[i + 1] : "";
  if (!out) { console.error("Aufruf: node tools/quarantine-fetch.mjs --out <Ordner> [--mit-probe]"); process.exit(2); }
  const token = readToken();
  if (token.length < 16) { console.error("READ_TOKEN fehlt im Schlüsselbund (questbond-feedback-read-token)"); process.exit(2); }
  try {
    const done = await fetchAll({ out, token, withProbe: args.includes("--mit-probe") });
    for (const d of done) console.log(`${d.id} ${d.status}`);
    const n = (s) => done.filter((d) => d.status === s).length;
    console.log(`neu: ${done.length} (ok ${n("ok")}, unlesbar ${n("unlesbar")}, leer ${n("leer")}, wartet ${n("wartet")})`);
  } catch (e) {
    console.error("Fehler: " + e.message);
    process.exit(1);
  }
}
