// «رقيب» agent API: the only door the Windows agent on employee PCs uses.
//   POST /agent/enroll      one-time code + the PC's new public key → device id + config
//   POST /agent/heartbeat   every minute → commands, config version, update offer
//   POST /agent/ingest      a batch of finished minutes + events (same batch id twice = stored once)
//   POST /agent/screenshot  raw WebP body, metadata in the X-Raqeeb-Meta header
//   POST /agent/config      the merged policy
//   POST /agent/update      the release this device should run (or null)
//   POST /agent/download    the bytes of that release (the agent checks its SHA-256 and signature itself)
//
// Every request except enroll is signed with the device's Ed25519 key:
//   X-Raqeeb-Device, X-Raqeeb-Time (unix ms), X-Raqeeb-Nonce (uuid), X-Raqeeb-Signature (base64) over
//   "RAQEEB1\n<route>\n<time>\n<nonce>\n<sha256 hex of the body>\n<X-Raqeeb-Meta or empty>"
// enroll is signed the same way with the key being enrolled (proves the PC holds the private key).
// The database refuses a reused nonce, a time more than 10 minutes off, and a revoked device.
// Pure logic with injected dependencies so it can be tested without Supabase.

type Bytes = Uint8Array<ArrayBuffer>;

export interface RpcError { code?: string; message: string }
export interface Deps {
  rpc(fn: string, args: Record<string, unknown>): Promise<{ data: unknown; error: RpcError | null }>;
  /** Puts the screenshot in the private bucket (overwrites: a retry is the same file). */
  upload(path: string, bytes: Bytes): Promise<void>;
  /** Deletes old screenshots from the bucket (retention, database 0079). */
  remove(paths: string[]): Promise<void>;
  /** Fetches a release file (GitHub release assets need the server's token; the agent never sees it). */
  fetchRelease(url: string): Promise<Response>;
}

export const MAX_JSON = 2_000_000;
export const MAX_SHOT = 3_000_000;
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const ROUTES = ["enroll", "heartbeat", "ingest", "screenshot", "config", "update", "download"] as const;
type Route = (typeof ROUTES)[number];

function json(status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json", "Cache-Control": "no-store" } });
}
const fail = (status: number, message: string) => json(status, { ok: false, message });

export function routeOf(url: string): Route | null {
  const parts = new URL(url).pathname.split("/").filter(Boolean);
  const i = parts.lastIndexOf("agent");
  const r = i >= 0 ? parts[i + 1] : undefined;
  return r && (ROUTES as readonly string[]).includes(r) && i + 2 === parts.length ? (r as Route) : null;
}

export function b64decode(s: string): Bytes | null {
  try {
    const bin = atob(s.trim());
    return Uint8Array.from(bin, (c) => c.charCodeAt(0));
  } catch {
    return null;
  }
}

export async function sha256hex(bytes: Bytes): Promise<string> {
  const h = new Uint8Array(await crypto.subtle.digest("SHA-256", bytes));
  return Array.from(h, (b) => b.toString(16).padStart(2, "0")).join("");
}

export function signedText(route: string, time: string, nonce: string, bodyHash: string, meta: string): Bytes {
  return new TextEncoder().encode(`RAQEEB1\n${route}\n${time}\n${nonce}\n${bodyHash}\n${meta}`);
}

export async function verifyEd25519(publicKey: Bytes, signature: Bytes, data: Bytes): Promise<boolean> {
  if (publicKey.length !== 32 || signature.length !== 64) return false;
  try {
    const key = await crypto.subtle.importKey("raw", publicKey, { name: "Ed25519" }, false, ["verify"]);
    return await crypto.subtle.verify("Ed25519", key, signature, data);
  } catch {
    return false;
  }
}

/** Database error → HTTP status. 4xx tells the agent not to resend the same thing; 5xx = try again later. */
/** a database refusal: the PC gets the message, the server log gets the details (codes only, no request data) */
function rpcFail(fn: string, e: RpcError): Response {
  const status = statusFor(e);
  if (status >= 500 || status === 400) {
    console.error(`${fn}: ${e.code ?? "?"} ${e.message}${(e as { details?: string }).details ? ` — ${(e as { details?: string }).details}` : ""}`);
  }
  return fail(status, e.message);
}

export function statusFor(e: RpcError): number {
  const c = e.code ?? "";
  if (c === "28000") return 401;
  if (c === "42501") return 403;
  if (c === "23505") return 409;
  if (c === "54000") return 413;
  if (c.startsWith("22")) return 400;
  return 500;
}

function isWebp(b: Bytes): boolean {
  return b.length > 12 && b[0] === 0x52 && b[1] === 0x49 && b[2] === 0x46 && b[3] === 0x46 &&
    b[8] === 0x57 && b[9] === 0x45 && b[10] === 0x42 && b[11] === 0x50;
}

function clientIp(req: Request): string | null {
  const f = req.headers.get("x-forwarded-for");
  return (f ? f.split(",")[0].trim() : req.headers.get("x-real-ip")) || null;
}

async function readBody(req: Request, max: number): Promise<Bytes | null> {
  const declared = Number(req.headers.get("content-length") ?? "0");
  if (declared > max) return null;
  const b = new Uint8Array(await req.arrayBuffer());
  return b.length > max ? null : b;
}

export async function handle(req: Request, deps: Deps): Promise<Response> {
  if (req.method !== "POST") return fail(405, "POST only");
  const route = routeOf(req.url);
  if (!route) return fail(404, "unknown route");

  const body = await readBody(req, route === "screenshot" ? MAX_SHOT : MAX_JSON);
  if (!body) return fail(413, "body too big");

  const time = req.headers.get("x-raqeeb-time") ?? "";
  const nonce = req.headers.get("x-raqeeb-nonce") ?? "";
  const sig = b64decode(req.headers.get("x-raqeeb-signature") ?? "");
  const meta = req.headers.get("x-raqeeb-meta") ?? "";
  if (!/^\d{12,14}$/.test(time) || !UUID_RE.test(nonce) || !sig) return fail(401, "missing or bad signature headers");
  const text = signedText(route, time, nonce, await sha256hex(body), meta);
  const ts = new Date(Number(time)).toISOString();

  let parsed: Record<string, unknown> = {};
  if (route !== "screenshot" && route !== "download" && body.length) {
    try {
      const v = JSON.parse(new TextDecoder().decode(body));
      if (!v || typeof v !== "object" || Array.isArray(v)) return fail(400, "body must be a JSON object");
      parsed = v;
    } catch {
      return fail(400, "body is not JSON");
    }
  }

  // ---------- enroll: no device yet; the signature is checked with the key being enrolled ----------
  if (route === "enroll") {
    const key = b64decode(String(parsed.public_key ?? ""));
    if (!key || key.length !== 32) return fail(400, "public_key must be 32 bytes base64");
    if (!(await verifyEd25519(key, sig, text))) return fail(401, "bad signature");
    if (Math.abs(Date.now() - Number(time)) > 600_000) return fail(400, "PC clock is more than 10 minutes off");
    const info = parsed.info && typeof parsed.info === "object" ? parsed.info : {};
    const { data, error } = await deps.rpc("agent_enroll", {
      p_code: String(parsed.code ?? ""), p_public_key: String(parsed.public_key), p_info: info,
    });
    if (error) return fail(statusFor(error), error.message);
    return json(201, { ok: true, ...(data as Record<string, unknown>) });
  }

  // ---------- everything else: a known device, a good signature ----------
  const device = req.headers.get("x-raqeeb-device") ?? "";
  if (!UUID_RE.test(device)) return fail(401, "missing device id");
  const k = await deps.rpc("agent_key", { p_device: device });
  if (k.error) return fail(500, k.error.message);
  const key = typeof k.data === "string" ? b64decode(k.data) : null;
  if (!key) return fail(401, "device not enrolled");
  if (!(await verifyEd25519(key, sig, text))) return fail(401, "bad signature");
  const auth = { p_device: device, p_nonce: nonce, p_ts: ts };

  const call = async (fn: string, args: Record<string, unknown>) => {
    const { data, error } = await deps.rpc(fn, { ...auth, ...args });
    return error ? rpcFail(fn, error) : json(200, { ok: true, data });
  };

  switch (route) {
    case "heartbeat": {
      const { data, error } = await deps.rpc("agent_heartbeat", { ...auth, p_ip: clientIp(req), p_body: parsed });
      if (error) return rpcFail("agent_heartbeat", error);
      // retention work the database hands out now and then: never shown to the PC, never fails the heartbeat
      const { purge, ...reply } = (data ?? {}) as Record<string, unknown>;
      if (Array.isArray(purge) && purge.length) {
        const paths = purge.filter((p): p is string => typeof p === "string");
        try {
          await deps.remove(paths);
          await deps.rpc("agent_purge_done", { p_paths: paths });
        } catch (e) {
          console.error(`retention: ${(e as Error).message}`); // the same files come back in 10 minutes
        }
      }
      return json(200, { ok: true, data: reply });
    }
    case "config":
      return call("agent_config", {});
    case "update":
      return call("agent_update", {});
    case "ingest": {
      const batch = String(parsed.batch_id ?? "");
      if (!UUID_RE.test(batch)) return fail(400, "batch_id must be a uuid");
      return call("agent_ingest", { p_batch: batch, p_body: { minutes: parsed.minutes ?? [], events: parsed.events ?? [] } });
    }
    case "screenshot": {
      if (!isWebp(body)) return fail(400, "screenshot must be WebP");
      let m: Record<string, unknown>;
      try {
        m = JSON.parse(meta);
      } catch {
        return fail(400, "X-Raqeeb-Meta must be JSON");
      }
      if (!m || typeof m !== "object" || !UUID_RE.test(String(m.id ?? ""))) return fail(400, "meta.id must be a uuid");
      const { data, error } = await deps.rpc("agent_screenshot", { ...auth, p_meta: { ...m, bytes: body.length } });
      if (error) return fail(statusFor(error), error.message);
      const r = data as { path: string; stored: boolean };
      if (!r.stored) {
        try {
          await deps.upload(r.path, body);
        } catch (e) {
          return fail(503, `storage: ${(e as Error).message}`);
        }
        const s = await deps.rpc("agent_screenshot_stored", { p_device: device, p_id: m.id });
        if (s.error) return fail(500, s.error.message);
      }
      return json(200, { ok: true, data: { id: m.id, stored: true } });
    }
    case "download": {
      const { data, error } = await deps.rpc("agent_update", auth);
      if (error) return fail(statusFor(error), error.message);
      const rel = data as { url: string; version: string; sha256: string } | null;
      if (!rel) return fail(404, "no update for this device");
      const up = await deps.fetchRelease(rel.url);
      if (!up.ok || !up.body) return fail(502, `release download failed (${up.status})`);
      return new Response(up.body, {
        status: 200,
        headers: {
          "Content-Type": "application/octet-stream", "Cache-Control": "no-store",
          "X-Raqeeb-Version": rel.version, "X-Raqeeb-Sha256": rel.sha256,
          ...(up.headers.get("content-length") ? { "Content-Length": up.headers.get("content-length")! } : {}),
        },
      });
    }
  }
  return fail(404, "unknown route");
}
