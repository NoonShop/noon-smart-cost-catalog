// "Invite user" (Settings page): an admin invites someone by email with a role and, for editors,
// the permissions they get. Pure logic with injected dependencies so it can be tested without Supabase.

export type Role = "admin" | "editor" | "viewer";

export const PERMISSIONS = [
  "import", "sync_catalog", "sync_product", "edit_details", "edit_quantity_discount", "manual_cost", "noon_price",
  "team_send", "team_work", "team_manage",
  "monitor_view_all", "monitor_view_group", "monitor_screenshots", "monitor_alerts", "monitor_manage",
] as const;

export interface Account {
  id: string;
  /** true once the person opened the invitation / signed in at least once */
  accepted: boolean;
}

export interface Deps {
  getUser(authHeader: string | null): Promise<{ id: string; email?: string } | null>;
  getProfile(userId: string): Promise<{ role: Role; active: boolean; full_name?: string | null } | null>;
  /** Existing account with this email (case-insensitive), or null. */
  findAccount(email: string): Promise<Account | null>;
  /** Sends the invitation email. Returns the new (or existing, not yet accepted) user id. Throws on failure. */
  invite(email: string, fullName: string | null): Promise<string>;
  /** Creates the invitation link without sending any email (used when the email could not be sent). */
  inviteLink(email: string, fullName: string | null): Promise<{ userId: string; link: string }>;
  /** Sets role / active / permissions / invited_by on the profile and writes the access log. */
  grant(row: {
    userId: string; email: string; fullName: string | null; role: Role; permissions: string[];
    invitedBy: string; action: "invited" | "re_invited";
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

const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

/** Errors that mean "the account is fine but the email could not be delivered". */
export function isEmailDeliveryError(message: string): boolean {
  return /not authori[sz]ed|error sending|sending (the )?(invite|confirmation|magic)|smtp|rate limit|over_email_send_rate_limit/i.test(message);
}

export async function handle(req: Request, deps: Deps): Promise<Response> {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json(405, { ok: false, message: "استخدم POST" });

  const caller = await deps.getUser(req.headers.get("Authorization"));
  if (!caller) return json(401, { ok: false, message: "لازم تسجل دخول الأول" });
  const me = await deps.getProfile(caller.id);
  if (!me || !me.active || me.role !== "admin") {
    return json(403, { ok: false, message: "دعوة المستخدمين متاحة للمدير فقط" });
  }

  let body: Record<string, unknown> = {};
  try { body = await req.json(); } catch { /* empty */ }
  const email = String(body.email ?? "").trim().toLowerCase();
  const fullName = String(body.full_name ?? "").trim() || null;
  const role = String(body.role ?? "") as Role;
  if (!EMAIL_RE.test(email)) return json(400, { ok: false, message: "اكتب بريد إلكتروني صحيح" });
  if (!["admin", "editor", "viewer"].includes(role)) return json(400, { ok: false, message: "اختار الصلاحية: مدير أو محرر أو مشاهد" });

  let permissions: string[] = [];
  if (role === "admin") permissions = [...PERMISSIONS];
  if (role === "editor") {
    const asked = Array.isArray(body.permissions) ? body.permissions.map(String) : [];
    const unknown = asked.filter((p) => !(PERMISSIONS as readonly string[]).includes(p));
    if (unknown.length) return json(400, { ok: false, message: `صلاحية غير معروفة: ${unknown.join("، ")}` });
    permissions = [...new Set(asked)].sort();
    if (!permissions.length) return json(400, { ok: false, message: "اختار صلاحية واحدة على الأقل للمحرر" });
  }

  const existing = await deps.findAccount(email);
  if (existing?.accepted) {
    return json(409, {
      ok: false,
      message: "البريد ده عنده حساب بالفعل — غيّر صلاحيته من جدول المستخدمين",
      user_id: existing.id,
    });
  }
  const action = existing ? "re_invited" : "invited";

  let userId: string;
  let link: string | null = null;
  try {
    userId = await deps.invite(email, fullName);
  } catch (e) {
    const msg = e instanceof Error ? e.message : String(e);
    if (!isEmailDeliveryError(msg)) return json(502, { ok: false, message: `تعذر إرسال الدعوة: ${msg}` });
    // The email could not be sent (e.g. no email provider connected yet): create the link instead.
    try {
      const r = await deps.inviteLink(email, fullName);
      userId = r.userId;
      link = r.link;
    } catch (e2) {
      return json(502, { ok: false, message: `تعذر إنشاء الدعوة: ${e2 instanceof Error ? e2.message : String(e2)}` });
    }
  }

  try {
    await deps.grant({ userId, email, fullName, role, permissions, invitedBy: caller.id, action });
  } catch (e) {
    const msg = e instanceof Error ? e.message : String(e);
    return json(500, { ok: false, message: `الدعوة اتبعتت، بس الصلاحيات ما اتحفظتش: ${msg}. افتح المستخدم من القايمة وحط صلاحياته.` });
  }

  if (link) {
    return json(201, {
      ok: true, emailed: false, link, user_id: userId,
      message: "الحساب اتعمل بس الإيميل متبعتش (خدمة الإيميل مش متوصلة). انسخ لينك الدعوة وابعته له بنفسك — صالح لفترة محدودة.",
    });
  }
  return json(201, {
    ok: true, emailed: true, user_id: userId,
    message: action === "re_invited" ? `اتبعتت الدعوة تاني لـ ${email}` : `اتبعتت دعوة لـ ${email}`,
  });
}
