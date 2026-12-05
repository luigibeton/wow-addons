// Put a group on the worker's allow list (or take it off) without the group code leaving
// this computer: the code is read from the launcher config (or typed in, not echoed), only
// the derived feedback group id and HMAC key go to the worker's admin endpoint.
//
//   QB_FEEDBACK_ADMIN_TOKEN=<admin token> node tools/allow-group.mjs [--config <launcher config.json>] [--remove] [--url <worker>]
//
// Without --config the code is asked for on the terminal. Prints only the group id.
import { readFileSync } from "node:fs";
import { deriveFeedback } from "./derive.mjs";

const args = process.argv.slice(2);
const opt = (name) => { const i = args.indexOf(name); return i >= 0 ? args[i + 1] : undefined; };
const url = (opt("--url") || "https://questbond-feedback.baeblade.workers.dev").replace(/\/$/, "");
const token = process.env.QB_FEEDBACK_ADMIN_TOKEN || "";
if (token.length < 16) { console.error("QB_FEEDBACK_ADMIN_TOKEN fehlt (admin token of the worker; the read token cannot allow)"); process.exit(2); }

async function askHidden(prompt) {
  process.stdout.write(prompt);
  const stdin = process.stdin;
  if (stdin.isTTY) stdin.setRawMode(true);
  let s = "";
  for await (const chunk of stdin) {
    for (const ch of chunk.toString("utf8")) {
      if (ch === "\r" || ch === "\n") { if (stdin.isTTY) stdin.setRawMode(false); process.stdout.write("\n"); return s; }
      if (ch === "\u0003") process.exit(130);
      s += ch;
    }
  }
  return s;
}

const cfg = opt("--config");
const code = cfg ? JSON.parse(readFileSync(cfg, "utf8")).code : await askHidden("Gruppencode (wird nicht angezeigt): ");
const { group, key } = await deriveFeedback(code);
const headers = { authorization: "Bearer " + token, "content-type": "application/json" };
const res = args.includes("--remove")
  ? await fetch(`${url}/v1/admin/allow/${group}`, { method: "DELETE", headers })
  : await fetch(`${url}/v1/admin/allow`, { method: "POST", headers, body: JSON.stringify({ group, key, note: opt("--note") || "" }) });
console.log(res.status === 200 ? `ok: Gruppe ${group} ${args.includes("--remove") ? "entfernt" : "zugelassen"}` : `Fehler: HTTP ${res.status}`);
process.exit(res.status === 200 ? 0 : 1);
