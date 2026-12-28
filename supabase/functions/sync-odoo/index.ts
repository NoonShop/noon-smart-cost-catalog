// Supabase Edge Function: sync-odoo
// Secrets (set in Supabase → Edge Functions → Secrets):
//   GITHUB_TOKEN  fine-grained token, only this repo, permission "Actions: Read and write"
// Optional: GITHUB_REPO (default NoonShop/noon-smart-cost-catalog), GITHUB_WORKFLOW (default scheduled-jobs.yml)
import { createClient } from "npm:@supabase/supabase-js@2";
import { handle } from "./handler.ts";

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
const workflow = Deno.env.get("GITHUB_WORKFLOW") ?? "scheduled-jobs.yml";

const admin = createClient(url, serviceKey, { auth: { persistSession: false } });
const ago = (minutes: number) => new Date(Date.now() - minutes * 60_000).toISOString();

Deno.serve((req) => {
  // the Noon account of this request (شوب = public; others their own copy, migration 0130)
  let db: any = admin;
  let account = "shop";
  return handle(req, {
    async useAccount(userId, code) {
      const { data: schema } = await admin.rpc("account_allowed", { p_profile: userId, p_code: code });
      if (!schema) return false;
      db = schema === "public" ? admin : admin.schema(schema);
      account = (code || "shop").toLowerCase();
      return true;
    },
    async getUser(authHeader) {
      if (!authHeader) return null;
      const client = createClient(url, anonKey, {
        global: { headers: { Authorization: authHeader } },
        auth: { persistSession: false },
      });
      const { data, error } = await client.auth.getUser();
      return error || !data.user ? null : { id: data.user.id, email: data.user.email };
    },
    async getProfile(userId) {
      const { data } = await admin.from("profiles").select("role, active, full_name, permissions").eq("id", userId).maybeSingle();
      return data;
    },
    async runningRun() {
      const { data } = await db.from("cost_runs").select("id, started_at")
        .eq("status", "running").gte("started_at", ago(180)).order("id", { ascending: false }).limit(1);
      return data?.[0] ?? null;
    },
    async recentDispatch() {
      const { data } = await db.from("sync_requests").select("id, requested_at")
        .eq("status", "dispatched").gte("requested_at", ago(3)).limit(1);
      return data?.[0] ?? null;
    },
    async findProduct(sku) {
      const { data } = await db.from("products").select("sku, barcode, cost_locked").ilike("sku", sku.replace(/[%_\\]/g, "\\$&"))
        .limit(1);
      return data?.[0] ?? null;
    },
    async dispatch() {
      const token = Deno.env.get("GITHUB_TOKEN");
      if (!token) throw new Error("مفتاح GitHub غير مضبوط في إعدادات الدالة");
      const res = await ghFetch(`${ghApi}/repos/${repo}/actions/workflows/${workflow}/dispatches`, {
        method: "POST",
        headers: {
          Authorization: `Bearer ${token}`,
          Accept: "application/vnd.github+json",
          "X-GitHub-Api-Version": "2022-11-28",
          "User-Agent": "noon-smart-cost-catalog",
        },
        body: JSON.stringify({ ref: "main", inputs: { job: "cost-refresh", account } }),
      });
      if (res.status !== 204) throw new Error(`GitHub رد بـ ${res.status}`);
    },
    async record(row) {
      await db.from("sync_requests").insert(row);
    },
  });
});
