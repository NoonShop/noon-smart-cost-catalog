// Supabase Edge Function: noon-sync-product
// Secrets (Supabase → Edge Functions → Secrets), shared with sync-odoo / backup-now: GITHUB_TOKEN, GITHUB_REPO
// Deployed to our server by .github/workflows/deploy-server.yml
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
      account = (code || "shop").toLowerCase();
      db = schema === "public" ? admin : admin.schema(schema);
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
    async findProduct(sku) {
      const { data } = await db.from("products").select("sku, partner_sku")
        .ilike("sku", sku.replace(/[%_\\]/g, "\\$&")).limit(1);
      const p = data?.[0];
      return p ? { sku: p.sku, partner_sku: (p.partner_sku ?? "").trim() || null } : null;
    },
    async submittedTask(userId, sku) {
      const { data: product } = await db.from("products").select("id")
        .ilike("sku", sku.replace(/[%_\\]/g, "\\$&")).limit(1);
      const id = product?.[0]?.id;
      if (!id) return false;
      const { data } = await db.from("team_work_items").select("id").eq("product_id", id).eq("assignee", userId)
        .eq("status", "checking").gte("submitted_at", ago(60)).limit(1);
      return Boolean(data?.length);
    },
    async busy(sku) {
      const [run, request] = await Promise.all([
        db.from("noon_sync_runs").select("id").eq("trigger", "product").eq("scope_sku", sku)
          .eq("status", "running").gte("started_at", ago(15)).limit(1),
        db.from("noon_product_requests").select("id").eq("sku", sku).eq("status", "dispatched")
          .gte("requested_at", ago(2)).limit(1),
      ]);
      return Boolean(run.data?.length || request.data?.length);
    },
    async dispatch(sku) {
      const token = Deno.env.get("GITHUB_TOKEN");
      if (!token) throw new Error("مفتاح GitHub غير مضبوط في إعدادات الدالة");
      const res = await ghFetch(`${ghApi}/repos/${repo}/actions/workflows/noon-product.yml/dispatches`, {
        method: "POST",
        headers: {
          Authorization: `Bearer ${token}`,
          Accept: "application/vnd.github+json",
          "X-GitHub-Api-Version": "2022-11-28",
          "User-Agent": "noon-smart-cost-catalog",
        },
        body: JSON.stringify({ ref: "main", inputs: { sku, account } }),
      });
      if (res.status !== 204) throw new Error(`GitHub رد بـ ${res.status}`);
    },
    async record(row) {
      await db.from("noon_product_requests").insert(row);
    },
  });
});
