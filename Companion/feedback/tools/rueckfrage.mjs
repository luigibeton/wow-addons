// Follow-up questions (stage 2), owner only: needs ADMIN_TOKEN from the keychain
// (questbond-feedback-admin-token). Node 22, no dependencies, network only to the worker.
//
//   node tools/rueckfrage.mjs <FB-…> <frage> [<version>]   ask; frage from the fixed list
//   node tools/rueckfrage.mjs <FB-…> --zeigen              the questions of a report (answered or not)
//   node tools/rueckfrage.mjs <FB-…> --loeschen            withdraw all questions of the report
//
// Fixed list (src/quarantine.js RUECKFRAGEN): funktion_genau ("Was genau soll die Funktion tun?"),
// jedes_mal ("Tritt es jedes Mal auf?"), tl_debug ("Bitte /tl debug einschalten und nochmal
// spielen"), screenshot ("Screenshot fehlt"), geloest <version> ("Gelöst in Version X"). No free
// text: the launcher only gets the id and shows its own text. It asks for questions together
// with its hello (about every 30 minutes, at most every 10), a dot on "Feedback senden" shows them.
import { pathToFileURL } from "node:url";
import { RUECKFRAGEN, VERSION } from "../src/quarantine.js";
import { WORKER, readToken } from "./quarantine-fetch.mjs";

const ID = /^FB-[0-9A-HJKMNP-TV-Z]{4}(?:-[0-9A-HJKMNP-TV-Z]{4}){3}$/;
const USAGE = `Aufruf: node tools/rueckfrage.mjs <FB-…> (${RUECKFRAGEN.join("|")} [<version>] | --zeigen | --loeschen)`;

export async function rueckfrage(args, { token, base = WORKER } = {}) {
  const [id, what, version] = args;
  if (!ID.test(id || "") || !what) throw new Error(USAGE);
  const req = (method, path, body) => fetch(base + path, { method, signal: AbortSignal.timeout(30000),
    headers: { authorization: "Bearer " + token, "content-type": "application/json" }, body: body && JSON.stringify(body) });
  let res;
  if (what === "--zeigen") res = await req("GET", "/v1/admin/rueckfrage/" + id);
  else if (what === "--loeschen") res = await req("DELETE", "/v1/admin/rueckfrage/" + id);
  else {
    if (!RUECKFRAGEN.includes(what)) throw new Error(`unbekannte Frage "${what}". ${USAGE}`);
    if ((what === "geloest") !== (version !== undefined)) throw new Error("eine Version gehört nur und immer zu geloest");
    if (version !== undefined && !VERSION.test(version)) throw new Error("Version wie 1.6.3");
    res = await req("POST", "/v1/admin/rueckfrage", { id, frage: what, ...(version ? { version } : {}) });
  }
  const out = await res.json().catch(() => ({}));
  if (res.status !== 200) throw new Error(`HTTP ${res.status} ${out.error || ""}`);
  return out;
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const token = readToken("questbond-feedback-admin-token");
  if (token.length < 16) { console.error("ADMIN_TOKEN fehlt im Schlüsselbund (questbond-feedback-admin-token)"); process.exit(2); }
  try {
    const out = await rueckfrage(process.argv.slice(2), { token });
    for (const q of out.fragen || []) console.log(`${q.frage}${q.version ? " " + q.version : ""}: ${q.beantwortet ? "beantwortet mit " + q.beantwortet : "offen"}`);
    if (out.ok && !out.fragen) console.log("ok");
  } catch (e) {
    console.error(e.message);
    process.exit(1);
  }
}
