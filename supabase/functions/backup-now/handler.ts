// "نسخة احتياطية الآن" button: admins only. Records the request, then starts the db-backup workflow on GitHub Actions.
// Pure logic with injected dependencies so it can be tested without Supabase or GitHub.

export interface Deps {
  getUser(authHeader: string | null): Promise<{ id: string; email?: string } | null>;
  getProfile(userId: string): Promise<{ role: string; active: boolean; full_name?: string | null } | null>;
  /** A backup requested or running in the last hour? */
  activeBackup(): Promise<{ id: number; status: string } | null>;
  /** Inserts the request row and returns its id. */
  createRequest(row: { requested_by: string; requester: string | null }): Promise<number>;
  markFailed(id: number, message: string): Promise<void>;
  /** Asks GitHub to run the backup workflow for this request. Throws on failure. */
  dispatch(requestId: number): Promise<void>;
}

export const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(status: number, body: Record<string, unknown>): Response {
  return new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });
}

export async function handle(req: Request, deps: Deps): Promise<Response> {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json(405, { ok: false, message: "استخدم POST" });

  const user = await deps.getUser(req.headers.get("Authorization"));
  if (!user) return json(401, { ok: false, message: "لازم تسجل دخول الأول" });

  const profile = await deps.getProfile(user.id);
  if (!profile || !profile.active || profile.role !== "admin") {
    return json(403, { ok: false, message: "النسخة الاحتياطية متاحة للمدير فقط" });
  }

  const active = await deps.activeBackup();
  if (active) return json(409, { ok: false, message: "فيه نسخة احتياطية شغالة بالفعل — استنى لما تخلص" });

  const id = await deps.createRequest({ requested_by: user.id, requester: profile.full_name || user.email || null });
  try {
    await deps.dispatch(id);
  } catch (e) {
    const message = `تعذر بدء النسخة الاحتياطية: ${e instanceof Error ? e.message : String(e)}`;
    await deps.markFailed(id, message);
    return json(502, { ok: false, message });
  }
  return json(202, { ok: true, id, message: "بدأت النسخة الاحتياطية — بتاخد عادة من 2 لـ 5 دقايق" });
}
