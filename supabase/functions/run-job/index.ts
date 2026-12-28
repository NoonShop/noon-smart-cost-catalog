// Supabase Edge Function: run-job — the «شغّل» buttons in Settings → «صحة النظام» (admins only).
// Starts one of the background workflows on GitHub: the full Noon sync, the Noon sales catch-up, or the
// notification e-mails. Secrets (shared with sync-odoo / backup-now): GITHUB_TOKEN, GITHUB_REPO.
// Deployed to our server by .github/workflows/deploy-server.yml
import { createClient } from "npm:@supabase/supabase-js@2";

// GitHub sometimes drops a kept-alive connection (seen on our server 2026-12-13: "peer closed connection without
// sending TLS close_notify"); a network error (not an HTTP answer) is retried twice on a fresh connection.
async function ghFetch(url: string, init: RequestInit): Promise<Response> {
  for (let attempt = 1; ; attempt++) {
    try {
      return await fetch(url, init)
    } catch (e) {
      if (attempt >= 3) throw e
      await new Promise((r) => setTimeout(r, 400 * attempt))
    }
  }
}


const url = Deno.env.get("SUPABASE_URL")!;
const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const repo = Deno.env.get("GITHUB_REPO") ?? "NoonShop/noon-smart-cost-catalog";
// GitHub API address: the real one, or a stand-in in the end-to-end test (web/test/e2e/run_functions.sh)
const ghApi = Deno.env.get("GITHUB_API") ?? "https://api.github.com";
const admin = createClient(url, serviceKey, { auth: { persistSession: false } });

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (status: number, body: Record<string, unknown>) =>
  new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });

// job → workflow file, its inputs, and what to tell the person
const JOBS: Record<string, { workflow: string; inputs?: Record<string, string>; noon?: boolean; started: string }> = {
  noon_full: { workflow: "noon-sync.yml", inputs: { only: "" }, noon: true, started: "بدأت مزامنة نون الكاملة — بتاخد من نص ساعة لساعتين" },
  noon_sales: { workflow: "noon-sync.yml", inputs: { only: "sales,orders,movement" }, noon: true, started: "بدأت قراية مبيعات نون — حوالي 5 دقايق" },
  notify: { workflow: "notify.yml", started: "بدأ فحص الإشعارات وإرسال الإيميلات — دقيقة" },
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json(405, { ok: false, message: "استخدم POST" });
  const auth = req.headers.get("Authorization");
  if (!auth) return json(401, { ok: false, message: "لازم تسجل دخول الأول" });
  const client = createClient(url, anonKey, { global: { headers: { Authorization: auth } }, auth: { persistSession: false } });
  const { data: u, error: ue } = await client.auth.getUser();
  if (ue || !u.user) return json(401, { ok: false, message: "لازم تسجل دخول الأول" });
  const { data: profile } = await admin.from("profiles").select("role, active").eq("id", u.user.id).maybeSingle();
  if (!profile?.active || profile.role !== "admin") return json(403, { ok: false, message: "تشغيل المزامنات من هنا للمدير بس" });

  let job = "";
  let account = "";
  try { const b = await req.json(); job = String(b?.job ?? ""); account = String(b?.account ?? "").trim().toLowerCase(); } catch { /* no body */ }
  const spec = JOBS[job];
  if (!spec) return json(400, { ok: false, message: "مزامنة مش معروفة" });

  // Noon jobs run for one Noon account (شوب by default); its own copy of the data (migration 0130)
  let db: any = admin;
  if (spec.noon) {
    const { data: schema } = await admin.rpc("account_allowed", { p_profile: u.user.id, p_code: account });
    if (!schema) return json(403, { ok: false, message: "حساب نون ده مش متاح" });
    if (schema !== "public") db = admin.schema(schema);
    account = account || "shop";
  }

  if (spec.noon) {
    const since = new Date(Date.now() - 3 * 3600_000).toISOString();
    const { data: running } = await db.from("noon_sync_runs").select("id").eq("status", "running")
      .neq("trigger", "product").gte("started_at", since).limit(1);
    if (running?.length) return json(409, { ok: false, message: "فيه مزامنة نون شغالة دلوقتي — استنى لما تخلص" });
  }
  const token = Deno.env.get("GITHUB_TOKEN");
  if (!token) return json(500, { ok: false, message: "مفتاح GitHub غير مضبوط في إعدادات الدالة" });
  const res = await ghFetch(`${ghApi}/repos/${repo}/actions/workflows/${spec.workflow}/dispatches`, {
    method: "POST",
    headers: { Authorization: `Bearer ${token}`, Accept: "application/vnd.github+json", "X-GitHub-Api-Version": "2022-11-28",
               "User-Agent": "noon-smart-cost-catalog" },
    body: JSON.stringify({ ref: "main", ...(spec.inputs ? { inputs: spec.noon ? { ...spec.inputs, account } : spec.inputs } : {}) }),
  });
  if (res.status !== 204) return json(502, { ok: false, message: `تعذر البدء: GitHub رد بـ ${res.status}` });
  return json(202, { ok: true, message: spec.started });
});
