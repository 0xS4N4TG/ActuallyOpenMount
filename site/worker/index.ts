// Expiry service for share links. A share's key K is split as K = A xor B.
// The link carries A; this Worker keeps B until the link's expiry time, so a
// link stops working on time even when the sharer's Mac is off.
//
//   POST /api/k              {id, half, expires, revokeHash}  -> 201 | 400 | 409 | 413
//   GET  /api/k/<id>                                          -> 200 {half} | 404 | 410
//   POST /api/k/<id>/revoke  {token}                          -> 204 | 400 | 403 | 404
//
// Everything else is the static site (the ASSETS binding), including /sw.js.
// /s/dl/* is handled in the browser by that service worker; see fetch() below.

interface D1Result {
  meta: { changes?: number };
}
interface D1Statement {
  bind(...values: unknown[]): D1Statement;
  first<T>(): Promise<T | null>;
  run(): Promise<D1Result>;
}
interface Env {
  DB: { prepare(sql: string): D1Statement };
  ASSETS: { fetch(req: Request): Promise<Response> };
}

const MAX_BODY = 1024;
const MAX_LIFE = 90 * 86400 + 3600; // seconds ahead a link may expire

const json = (status: number, body?: unknown): Response =>
  new Response(body === undefined ? null : JSON.stringify(body), {
    status,
    headers: {
      "cache-control": "no-store",
      "x-content-type-options": "nosniff",
      ...(body === undefined ? {} : { "content-type": "application/json" }),
    },
  });
const err = (status: number, error: string) => json(status, { error });

const HEX32 = /^[0-9a-f]{32}$/;
const HEX64 = /^[0-9a-f]{64}$/;

function b64urlBytes(s: string): Uint8Array | null {
  if (!/^[A-Za-z0-9_-]+$/.test(s)) return null;
  try {
    const t = s.replace(/-/g, "+").replace(/_/g, "/");
    return Uint8Array.from(atob(t + "=".repeat((4 - (t.length % 4)) % 4)), (c) => c.charCodeAt(0));
  } catch {
    return null;
  }
}

// A 32-byte value in canonical base64url (43 chars, no padding).
function isHalf(s: unknown): s is string {
  if (typeof s !== "string" || s.length !== 43) return false;
  const b = b64urlBytes(s);
  if (!b || b.length !== 32) return false;
  return btoa(String.fromCharCode(...b)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "") === s;
}

async function sha256hex(bytes: Uint8Array<ArrayBuffer>): Promise<string> {
  const d = new Uint8Array(await crypto.subtle.digest("SHA-256", bytes));
  return Array.from(d, (x) => x.toString(16).padStart(2, "0")).join("");
}

function sameString(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let d = 0;
  for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}

// Reads at most MAX_BODY bytes of JSON. Returns a Response on any problem.
async function readJson(req: Request): Promise<Record<string, unknown> | Response> {
  const len = Number(req.headers.get("content-length"));
  if (len > MAX_BODY) return err(413, "body too large");
  const reader = req.body?.getReader();
  if (!reader) return err(400, "expected a JSON body");
  const parts: Uint8Array[] = [];
  let n = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    n += value.length;
    if (n > MAX_BODY) {
      await reader.cancel();
      return err(413, "body too large");
    }
    parts.push(value);
  }
  const all = new Uint8Array(n);
  let o = 0;
  for (const p of parts) {
    all.set(p, o);
    o += p.length;
  }
  try {
    const v: unknown = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(all));
    if (v && typeof v === "object" && !Array.isArray(v)) return v as Record<string, unknown>;
  } catch {}
  return err(400, "expected a JSON object");
}

const now = () => Math.floor(Date.now() / 1000);

async function register(req: Request, env: Env): Promise<Response> {
  const b = await readJson(req);
  if (b instanceof Response) return b;
  const keys = Object.keys(b).sort().join(",");
  if (keys !== "expires,half,id,revokeHash") return err(400, "expected id, half, expires and revokeHash");
  const { id, half, expires, revokeHash } = b;
  if (typeof id !== "string" || !HEX32.test(id)) return err(400, "bad id");
  if (!isHalf(half)) return err(400, "bad half");
  if (typeof expires !== "number" || !Number.isInteger(expires)) return err(400, "bad expires");
  const t = now();
  if (expires <= t || expires > t + MAX_LIFE) return err(400, "expires out of range");
  if (typeof revokeHash !== "string" || !HEX64.test(revokeHash)) return err(400, "bad revokeHash");
  // Insert-only: an existing id is never overwritten.
  const r = await env.DB.prepare(
    "INSERT INTO shares (id, half, expires, revoke_hash) VALUES (?, ?, ?, ?) ON CONFLICT (id) DO NOTHING",
  )
    .bind(id, half, expires, revokeHash)
    .run();
  return r.meta.changes ? json(201, {}) : err(409, "id exists");
}

async function fetchHalf(id: string, env: Env): Promise<Response> {
  const row = await env.DB.prepare("SELECT half, expires FROM shares WHERE id = ?").bind(id).first<{
    half: string;
    expires: number;
  }>();
  if (!row) return err(404, "unknown id");
  if (now() >= row.expires) {
    await env.DB.prepare("DELETE FROM shares WHERE id = ? AND expires <= ?").bind(id, now()).run();
    return err(410, "expired");
  }
  return json(200, { half: row.half });
}

async function revoke(id: string, req: Request, env: Env): Promise<Response> {
  const b = await readJson(req);
  if (b instanceof Response) return b;
  const token = typeof b.token === "string" && /^[0-9a-f]{64}$/.test(b.token) ? b.token : null;
  if (!token) return err(400, "bad token");
  const row = await env.DB.prepare("SELECT revoke_hash FROM shares WHERE id = ?").bind(id).first<{
    revoke_hash: string;
  }>();
  if (!row) return err(404, "unknown id");
  const raw = new Uint8Array(token.match(/../g)!.map((h) => parseInt(h, 16)));
  if (!sameString(await sha256hex(raw), row.revoke_hash)) return err(403, "wrong token");
  await env.DB.prepare("DELETE FROM shares WHERE id = ? AND revoke_hash = ?").bind(id, row.revoke_hash).run();
  return json(204);
}

async function api(req: Request, url: URL, env: Env): Promise<Response> {
  const path = url.pathname;
  const allow = (m: string) => {
    const r = err(405, "method not allowed");
    r.headers.set("allow", m);
    return r;
  };
  if (path === "/api/k") return req.method === "POST" ? register(req, env) : allow("POST");
  const m = /^\/api\/k\/([0-9a-f]{32})(\/revoke)?$/.exec(path);
  if (m) {
    if (m[2]) return req.method === "POST" ? revoke(m[1], req, env) : allow("POST");
    return req.method === "GET" ? fetchHalf(m[1], env) : allow("GET");
  }
  return err(404, "not found");
}

export default {
  async fetch(req: Request, env: Env): Promise<Response> {
    const url = new URL(req.url);
    if (url.pathname === "/api" || url.pathname.startsWith("/api/")) {
      try {
        return await api(req, url, env);
      } catch {
        return err(500, "internal error");
      }
    }
    // /s/dl/<id> is answered by the service worker (public/sw.js, scope /s/)
    // with a streamed download. It only gets here when no worker was running
    // (a browser without service workers, or one that was just cleared), so
    // say what happened instead of serving the site's 404 page as a "download".
    if (url.pathname.startsWith("/s/dl/")) {
      return new Response("This download can't start without the Lockling service worker. Go back to the share page and try again.", {
        status: 404,
        headers: { "cache-control": "no-store", "content-type": "text/plain; charset=utf-8", "x-content-type-options": "nosniff" },
      });
    }
    // Google's site-verification check wants this exact URL with a 200,
    // but asset routing redirects *.html to the extensionless path.
    if (url.pathname === "/googledd13dd71a6adf2d0.html") {
      const r = await env.ASSETS.fetch(new Request(new URL("/googledd13dd71a6adf2d0", url), req));
      return new Response(r.body, { status: 200, headers: r.headers });
    }
    return env.ASSETS.fetch(req);
  },

  // Daily: drop entries whose time is up (a viewer would get 410 anyway).
  async scheduled(_event: unknown, env: Env): Promise<void> {
    await env.DB.prepare("DELETE FROM shares WHERE expires <= ?").bind(now()).run();
  },
};
