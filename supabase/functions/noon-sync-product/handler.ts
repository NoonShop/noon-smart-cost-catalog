// "تحديث من نون" button on a product's page: checks who is asking, then starts the Noon product workflow.
// Pure logic with injected dependencies so it can be tested without Supabase or GitHub.

export interface Deps {
  getUser(authHeader: string | null): Promise<{ id: string; email?: string } | null>;
  getProfile(userId: string): Promise<{ role: string; active: boolean; full_name?: string | null; permissions?: string[] | null } | null>;
  /** The product (case-insensitive SKU) with its Partner SKU, or null. */
  findProduct(sku: string): Promise<{ sku: string; partner_sku: string | null } | null>;
  /** Did this person just submit a content / images task on this product (waiting for Noon to be read again)? (0097) */
  submittedTask?(userId: string, sku: string): Promise<boolean>;
  /** This product's update running, or asked for in the last few minutes? */
  busy(sku: string): Promise<boolean>;
  dispatch(sku: string): Promise<void>;
  /** Which Noon account (body.account, empty = شوب): false when this person may not use it. Then every
   *  lookup above works on that account's copy, and the workflow runs for it. */
  useAccount?(userId: string, code: string): Promise<boolean>;
  record(row: { sku: string; requested_by: string; requester: string | null; status: "dispatched" | "rejected" | "failed"; message: string }): Promise<void>;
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

  let asked = "";
  let account = "";
  try {
    const body = await req.json();
    if (body && typeof body.sku === "string") asked = body.sku.trim();
    if (body && typeof body.account === "string") account = body.account.trim();
  } catch { /* no body */ }
  if (!asked) return json(400, { ok: false, message: "اكتب الـ SKU" });

  if (deps.useAccount && !(await deps.useAccount(user.id, account))) {
    return json(403, { ok: false, message: "حساب نون ده مش متاح ليك" });
  }
  const profile = await deps.getProfile(user.id);
  const requester = profile?.full_name || user.email || null;
  let allowed = profile?.active && (profile.role === "admin" ||
    (profile.role === "editor" && (profile.permissions ?? []).includes("sync_product")));
  // an employee who just pressed «سلّمت» on a content / images task: Noon is read again so the check doesn't wait for the night
  if (!allowed && profile?.active && deps.submittedTask) allowed = await deps.submittedTask(user.id, asked);
  if (!allowed) {
    await deps.record({ sku: asked, requested_by: user.id, requester, status: "rejected", message: "صلاحية غير كافية" });
    return json(403, { ok: false, message: "تحديث المنتج من نون متاح للمدير، وللمحرر اللي معاه صلاحية مزامنة منتج" });
  }

  const product = await deps.findProduct(asked);
  if (!product) return json(404, { ok: false, message: `المنتج ${asked} غير موجود` });
  if (!product.partner_sku) return json(400, { ok: false, message: "المنتج مالوش Partner SKU — نون مابيعرفوش غير بيه" });
  if (await deps.busy(product.sku)) return json(409, { ok: false, message: "تحديث المنتج ده شغال بالفعل — استنى لما يخلص" });

  try {
    await deps.dispatch(product.sku);
  } catch (e) {
    const message = `تعذر بدء التحديث: ${e instanceof Error ? e.message : String(e)}`;
    await deps.record({ sku: product.sku, requested_by: user.id, requester, status: "failed", message });
    return json(502, { ok: false, message });
  }
  await deps.record({ sku: product.sku, requested_by: user.id, requester, status: "dispatched", message: "تم إرسال طلب التحديث من نون" });
  return json(202, { ok: true, message: "بدأ التحديث من نون — بياخد حوالي دقيقة" });
}
