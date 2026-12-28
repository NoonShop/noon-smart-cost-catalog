// "Sync from Odoo" button: checks who is asking, then starts the cost-refresh job on GitHub Actions.
// Pure logic with injected dependencies so it can be tested without Supabase or GitHub.

export type Role = "admin" | "editor" | "viewer";

export interface Deps {
  /** Returns the signed-in user for this request, or null. */
  getUser(authHeader: string | null): Promise<{ id: string; email?: string } | null>;
  getProfile(userId: string): Promise<{ role: Role; active: boolean; full_name?: string | null; permissions?: string[] | null } | null>;
  /** A cost refresh that is still running (started in the last few hours)? */
  runningRun(): Promise<{ id: number; started_at: string } | null>;
  /** A request already dispatched in the last few minutes (GitHub may not have started it yet)? */
  recentDispatch(): Promise<{ id: number; requested_at: string } | null>;
  /** The product asked for (case-insensitive SKU), or null. */
  findProduct(sku: string): Promise<{ sku: string; barcode: string | null; cost_locked: boolean } | null>;
  /** Which Noon account (body.account, empty = شوب): false when this person may not use it. Then the lookups and the
   *  request work on that account's copy; the Odoo job refreshes every account and each one takes its own request. */
  useAccount?(userId: string, code: string): Promise<boolean>;
  /** Asks GitHub to run the workflow. Throws on failure. */
  dispatch(): Promise<void>;
  record(row: {
    requested_by: string; requester: string | null; status: "dispatched" | "rejected" | "failed";
    message: string; target_sku: string | null;
  }): Promise<void>;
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

  // Optional body {"sku": "..."} → sync that product only; no body → whole catalog.
  let askedSku: string | null = null;
  let account = "";
  try {
    const body = await req.json();
    if (body && typeof body.sku === "string" && body.sku.trim()) askedSku = body.sku.trim();
    if (body && typeof body.account === "string") account = body.account.trim();
  } catch { /* no body */ }
  if (deps.useAccount && !(await deps.useAccount(user.id, account))) {
    return json(403, { ok: false, message: "حساب نون ده مش متاح ليك" });
  }

  const profile = await deps.getProfile(user.id);
  const requester = profile?.full_name || user.email || null;
  if (!profile || !profile.active || (profile.role !== "admin" && profile.role !== "editor")) {
    await deps.record({ requested_by: user.id, requester, status: "rejected", message: "صلاحية غير كافية", target_sku: askedSku });
    return json(403, { ok: false, message: "المزامنة متاحة للمدير والمحرر فقط" });
  }
  // editors need the matching permission (chosen by the admin)
  const needed = askedSku ? "sync_product" : "sync_catalog";
  if (profile.role === "editor" && !(profile.permissions ?? []).includes(needed)) {
    await deps.record({ requested_by: user.id, requester, status: "rejected", message: `بدون صلاحية ${needed}`, target_sku: askedSku });
    return json(403, {
      ok: false,
      message: askedSku ? "ليس لديك صلاحية مزامنة منتج واحد" : "ليس لديك صلاحية مزامنة الكتالوج كله",
    });
  }

  let targetSku: string | null = null;
  if (askedSku) {
    const product = await deps.findProduct(askedSku);
    if (!product) return json(404, { ok: false, message: `المنتج ${askedSku} غير موجود` });
    if (!product.barcode) return json(400, { ok: false, message: "المنتج ملهوش باركود — اكتب الباركود الأول واحفظه" });
    if (product.cost_locked) {
      return json(409, { ok: false, message: "تكلفة المنتج يدوية ومثبتة — ألغِ التثبيت الأول لو عايز تجيبها من Odoo" });
    }
    targetSku = product.sku;
  }

  const running = await deps.runningRun();
  if (running) {
    return json(409, { ok: false, message: "فيه تحديث شغال بالفعل — استنى لما يخلص", run_id: running.id });
  }
  const recent = await deps.recentDispatch();
  if (recent) {
    return json(409, { ok: false, message: "تم طلب مزامنة من دقايق وهتبدأ خلال لحظات" });
  }

  try {
    await deps.dispatch();
  } catch (e) {
    const message = `تعذر بدء المزامنة: ${e instanceof Error ? e.message : String(e)}`;
    await deps.record({ requested_by: user.id, requester, status: "failed", message, target_sku: targetSku });
    return json(502, { ok: false, message });
  }
  await deps.record({
    requested_by: user.id, requester, status: "dispatched", target_sku: targetSku,
    message: targetSku ? `تم إرسال طلب مزامنة المنتج ${targetSku}` : "تم إرسال طلب المزامنة",
  });
  return json(202, {
    ok: true,
    message: targetSku
      ? `بدأت مزامنة المنتج ${targetSku} — بتاخد عادة من 2 لـ 3 دقايق`
      : "بدأت المزامنة — بتاخد عادة من 2 لـ 5 دقايق",
  });
}
