// In-memory stand-ins for the Worker bindings (tests and tools/local-server.mjs only):
// memKV() for KV (async, with a tick between read and write like the real one) and memGuard()
// for the Guard Durable Object namespace (one GuardCore per name, requests one at a time).
import { GuardCore } from "../src/index.js";

const tick = () => new Promise((r) => setImmediate(r));

export function memKV() {
  const m = new Map();
  return {
    m,
    get: async (k, type) => {
      await tick();
      if (!m.has(k)) return null;
      const v = m.get(k).v;
      return type === "json" ? JSON.parse(v) : v;
    },
    getWithMetadata: async (k) => { await tick(); return m.has(k) ? { value: m.get(k).v, metadata: m.get(k).meta } : null; },
    put: async (k, v, o = {}) => { await tick(); m.set(k, { v, meta: o.metadata, ttl: o.expirationTtl }); },
    delete: async (k) => { await tick(); m.delete(k); },
    list: async ({ prefix }) => ({ keys: [...m.keys()].filter((k) => k.startsWith(prefix)).map((name) => ({ name, metadata: m.get(name).meta })), list_complete: true }),
  };
}

export function memGuard() {
  const objects = new Map();
  const object = (name) => {
    if (!objects.has(name)) {
      const m = new Map();
      objects.set(name, new GuardCore({
        get: (k) => (m.has(k) ? m.get(k).v : null),
        set: (k, v, exp) => { m.set(k, { v, exp }); },
        sweep: (now) => { for (const [k, e] of m) if (e.exp <= now) m.delete(k); },
      }));
    }
    return objects.get(name);
  };
  return {
    objects,
    idFromName: (name) => name,
    get: (name) => ({
      fetch: async (url, init) => {
        await tick();
        const args = JSON.parse(init.body);
        return new Response(JSON.stringify(new URL(url).pathname === "/count" ? object(name).count(args) : object(name).admit(args)));
      },
    }),
  };
}
