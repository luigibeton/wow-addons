// Measuring worker for the model comparison, run locally only with `wrangler dev` (Workers AI
// always runs at Cloudflare and counts against the account's neurons). It is never deployed:
// it has no KV, no tokens, no reports, only the made-up cases of faelle.mjs that run.mjs posts.
// POST / {model, rec} -> {view, raw, usage, ms, error}: the real quarantine view (src/quarantine.js)
// with the model switched by CLASSIFY_MODEL, plus what the model returned before the checks.
import { view } from "../../src/quarantine.js";

export default {
  async fetch(request, env) {
    if (request.method !== "POST") return new Response("POST", { status: 405 });
    const { model, rec } = await request.json();
    const seen = { raw: null, usage: null, ms: null, error: null };
    const ai = {
      run: async (m, input) => {
        const t = Date.now();
        try {
          const r = await env.AI.run(m, input);
          seen.ms = Date.now() - t;
          seen.raw = r && typeof r === "object" && "response" in r ? r.response : r;
          seen.usage = (r && r.usage) || null;
          return r;
        } catch (e) {
          seen.ms = Date.now() - t;
          seen.error = String(e && e.message || e).slice(0, 300);
          throw e;
        }
      },
    };
    const { view: v } = await view({ AI: ai, CLASSIFY_MODEL: model }, { id: "FB-TEST-TEST-TEST-TEST", t: 0, ...rec }, async () => true);
    return Response.json({ view: v, ...seen });
  },
};
