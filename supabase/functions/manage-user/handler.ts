// "Manage user" (Settings → المستخدمون): the admin edits an account — name, email, a new password (when someone forgot
// theirs and no email can be sent), or deletes an account that is switched off (a wrong email, an invite never used).
// Pure logic with injected dependencies so it can be tested without Supabase.

export interface Target { id: string; email: string; active: boolean; full_name: string | null }

export interface Deps {
  getUser(authHeader: string | null): Promise<{ id: string } | null>;
  getProfile(userId: string): Promise<{ role: string; active: boolean } | null>;
  getTarget(userId: string): Promise<Target | null>;
  emailTaken(email: string, exceptId: string): Promise<boolean>;
  setPassword(userId: string, password: string): Promise<void>;
  setEmail(userId: string, email: string): Promise<void>;
  setName(userId: string, name: string): Promise<void>;
  /** Removes the login and the profile. Throws when the account still has work recorded under it. */
  remove(userId: string): Promise<void>;
  log(row: { userId: string; email: string; by: string; old: unknown; now: unknown }): Promise<void>;
}

export const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (status: number, body: Record<string, unknown>) =>
  new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });
const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

export async function handle(req: Request, deps: Deps): Promise<Response> {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json(405, { ok: false, message: "استخدم POST" });
  const caller = await deps.getUser(req.headers.get("Authorization"));
  if (!caller) return json(401, { ok: false, message: "لازم تسجل دخول الأول" });
  const me = await deps.getProfile(caller.id);
  if (!me || !me.active || me.role !== "admin") return json(403, { ok: false, message: "تعديل المستخدمين للمدير بس" });

  let body: Record<string, unknown> = {};
  try { body = await req.json(); } catch { /* empty */ }
  const action = String(body.action ?? "");
  const id = String(body.user_id ?? "");
  const t = id ? await deps.getTarget(id) : null;
  if (!t) return json(404, { ok: false, message: "المستخدم ده مش موجود" });

  if (action === "set_password") {
    const pw = String(body.password ?? "");
    if (pw.length < 8) return json(400, { ok: false, message: "كلمة المرور لازم تبقى 8 حروف أو أرقام على الأقل" });
    if (pw.length > 72) return json(400, { ok: false, message: "كلمة المرور طويلة قوي (72 حرف بالكتير)" });
    await deps.setPassword(t.id, pw);
    await deps.log({ userId: t.id, email: t.email, by: caller.id, old: null, now: { password: "set_by_admin" } });
    return json(200, { ok: true, message: `اتغيرت كلمة المرور لـ ${t.full_name || t.email}. ابعتهاله بنفسك ويقدر يدخل بيها على طول.` });
  }

  if (action === "edit") {
    const name = body.full_name === undefined ? null : String(body.full_name).trim();
    const email = body.email === undefined ? null : String(body.email).trim().toLowerCase();
    if (name !== null && (name.length < 2 || name.length > 80)) return json(400, { ok: false, message: "اكتب اسم من 2 لـ 80 حرف" });
    if (email !== null && !EMAIL_RE.test(email)) return json(400, { ok: false, message: "اكتب بريد إلكتروني صحيح" });
    if (email !== null && email !== t.email.toLowerCase() && await deps.emailTaken(email, t.id)) {
      return json(409, { ok: false, message: "البريد ده عليه حساب تاني" });
    }
    const changes: Record<string, string> = {};
    if (email !== null && email !== t.email.toLowerCase()) { await deps.setEmail(t.id, email); changes.email = email; }
    if (name !== null && name !== (t.full_name ?? "")) { await deps.setName(t.id, name); changes.full_name = name; }
    if (!Object.keys(changes).length) return json(200, { ok: true, message: "مفيش تغيير" });
    await deps.log({ userId: t.id, email: changes.email ?? t.email, by: caller.id, old: { email: t.email, full_name: t.full_name }, now: changes });
    return json(200, { ok: true, message: `اتحفظت بيانات ${changes.full_name ?? t.full_name ?? changes.email ?? t.email}` });
  }

  if (action === "delete") {
    if (t.id === caller.id) return json(400, { ok: false, message: "مينفعش تمسح حسابك" });
    if (t.active) return json(400, { ok: false, message: "أوقف المستخدم الأول، وبعدها تقدر تمسحه" });
    try {
      await deps.remove(t.id);
    } catch (e) {
      const msg = e instanceof Error ? e.message : String(e);
      if (/foreign key|violates|still referenced/i.test(msg)) {
        return json(409, { ok: false, message: "الحساب ده عليه شغل متسجل باسمه (مهام أو تغييرات)، فمينفعش يتمسح — خليه موقوف" });
      }
      throw e;
    }
    return json(200, { ok: true, message: `اتمسح الحساب ${t.email}` });
  }
  return json(400, { ok: false, message: "طلب غير معروف" });
}
