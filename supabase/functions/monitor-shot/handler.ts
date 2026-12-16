// monitor-shot: one «رقيب» screenshot, for the «متابعة الأجهزة» page.
//
// GET ?id=<screenshot uuid>[&full=1] with the viewer's own Authorization header.
// The permission and scope check is the database's (public.monitor_shot_open, called AS the viewer): it returns the
// storage path, and writes the audit log when the picture is opened full size. Only then the file is read from the
// private bucket with the service key and streamed back — no signed URL ever leaves the server, and the internal
// storage address does not have to be reachable from the browser.

export interface Deps {
  /** public.monitor_shot_open(id, full) called with the viewer's token: the storage path, or a database error */
  open(authHeader: string, id: string, full: boolean): Promise<{ path: string | null; error: { code?: string; message: string } | null }>;
  /** the file's bytes from the private bucket, or null when it is missing */
  download(path: string): Promise<Uint8Array | null>;
}

export const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "GET, OPTIONS",
};

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function json(status: number, message: string): Response {
  return new Response(JSON.stringify({ ok: false, message }), { status, headers: { ...CORS, "Content-Type": "application/json" } });
}

export function statusFor(code: string | undefined): number {
  if (code === "42501") return 403;
  if (code === "P0002") return 404;
  if (code === "PGRST301" || code === "28000") return 401;
  if (code?.startsWith("22")) return 400;
  return 500;
}

export async function handle(req: Request, deps: Deps): Promise<Response> {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "GET") return json(405, "استخدم GET");

  const auth = req.headers.get("Authorization") ?? "";
  if (!/^Bearer\s+\S+/.test(auth)) return json(401, "لازم تسجل دخول الأول");
  const url = new URL(req.url);
  const id = url.searchParams.get("id") ?? "";
  if (!UUID_RE.test(id)) return json(400, "رقم اللقطة غلط");
  const full = url.searchParams.get("full") === "1";

  const { path, error } = await deps.open(auth, id, full);
  if (error) return json(statusFor(error.code), statusFor(error.code) === 500 ? "حصلت مشكلة، جرّب تاني" : error.message);
  if (!path) return json(404, "اللقطة دي مش موجودة");

  const bytes = await deps.download(path);
  if (!bytes) return json(404, "ملف اللقطة مش موجود على السيرفر");
  return new Response(bytes as Uint8Array<ArrayBuffer>, {
    status: 200,
    headers: {
      ...CORS,
      "Content-Type": "image/webp",
      // private: the browser may keep it, shared caches must not
      "Cache-Control": "private, max-age=3600",
      "X-Content-Type-Options": "nosniff",
    },
  });
}
