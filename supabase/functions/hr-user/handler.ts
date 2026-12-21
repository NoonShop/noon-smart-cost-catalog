// "hr-user": الـ HR بيعمل دخول لموظف (أو يغيّر كلمة السر بتاعته) من صفحة شؤون الموظفين.
// الموظف اللي ملوش إيميل بيتعمله إيميل داخلي من كوده، ويدخل بالكود أو الموبايل.
// الحساب بيتعمل «مشاهد» ومتفعّل، فبيشوف صفحته في شؤون الموظفين بس (والصلاحيات تتظبط من الإعدادات).
// Pure logic with injected dependencies so it can be tested without Supabase.

export interface Employee { id: string; code: string | null; full_name: string; email: string | null; profile_id: string | null }
export interface Deps {
  getUser(authHeader: string | null): Promise<{ id: string } | null>;
  isHrManager(userId: string): Promise<boolean>;
  roleOf(userId: string): Promise<string | null>;   // admin / editor / viewer
  getEmployee(id: string): Promise<Employee | null>;
  emailTaken(email: string): Promise<boolean>;
  createLogin(email: string, password: string, fullName: string): Promise<string>;   // returns the new user id
  setPassword(userId: string, password: string): Promise<void>;
  activate(userId: string, fullName: string): Promise<void>;
  link(employeeId: string, userId: string): Promise<void>;
  log(row: { actor: string; employee_id: string; email: string }): Promise<void>;
}

export const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (status: number, body: Record<string, unknown>) =>
  new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });

export const internalEmail = (code: string) => `${code.toLowerCase().replace(/[^a-z0-9]/g, "") || "staff"}@staff.hr.local`;

export async function handle(req: Request, deps: Deps): Promise<Response> {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json(405, { ok: false, message: "استخدم POST" });
  const caller = await deps.getUser(req.headers.get("Authorization"));
  if (!caller) return json(401, { ok: false, message: "لازم تسجل دخول الأول" });
  if (!(await deps.isHrManager(caller.id))) return json(403, { ok: false, message: "مش مسموح: محتاج صلاحية شؤون الموظفين" });

  let body: Record<string, unknown> = {};
  try { body = await req.json(); } catch { /* empty */ }
  const password = String(body.password ?? "");
  if (password.length < 6) return json(400, { ok: false, message: "كلمة السر لازم 6 حروف أو أكتر" });
  const emp = await deps.getEmployee(String(body.employee_id ?? ""));
  if (!emp) return json(404, { ok: false, message: "الموظف مش موجود" });

  if (emp.profile_id) {
    // كلمة سر مدير أو محرر بيغيّرها المدير بس (من الإعدادات أو من هنا)
    const role = await deps.roleOf(emp.profile_id);
    if (role !== "viewer" && (await deps.roleOf(caller.id)) !== "admin") {
      return json(403, { ok: false, message: "الحساب ده مدير أو محرر: كلمة السر بتاعته بيغيّرها المدير بس" });
    }
    await deps.setPassword(emp.profile_id, password);
    await deps.log({ actor: caller.id, employee_id: emp.id, email: "" });
    return json(200, { ok: true, created: false });
  }
  if (!emp.email && !emp.code) return json(400, { ok: false, message: "اكتب كود الموظف الأول عشان يدخل بيه" });
  const email = (emp.email || internalEmail(emp.code || "")).toLowerCase();
  if (await deps.emailTaken(email)) {
    return json(409, { ok: false, message: `فيه حساب على الموقع بالإيميل ${email}. اربطه بالموظف من «حسابه على الموقع» بدل ما تعمل حساب جديد.` });
  }
  const userId = await deps.createLogin(email, password, emp.full_name);
  await deps.activate(userId, emp.full_name);
  await deps.link(emp.id, userId);
  await deps.log({ actor: caller.id, employee_id: emp.id, email });
  return json(200, { ok: true, created: true, email });
}
