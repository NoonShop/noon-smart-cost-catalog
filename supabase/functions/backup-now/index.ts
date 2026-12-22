// Supabase Edge Function: backup-now
// Secrets (Supabase → Edge Functions → Secrets), shared with sync-odoo:
//   GITHUB_TOKEN  fine-grained token, only this repo, permission "Actions: Read and write"
//   GITHUB_REPO   owner/repo of the code, e.g. NoonShop/noon-smart-cost-catalog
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

Deno.serve((req) =>
  handle(req, {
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
      const { data } = await admin.from("profiles").select("role, active, full_name").eq("id", userId).maybeSingle();
      return data;
    },
    async activeBackup() {
      const { data } = await admin.from("db_backups").select("id, status")
        .in("status", ["requested", "running"]).gte("requested_at", ago(60)).limit(1);
      return data?.[0] ?? null;
    },
    async createRequest(row) {
      const { data, error } = await admin.from("db_backups")
        .insert({ ...row, trigger: "manual", status: "requested" }).select("id").single();
      if (error) throw new Error(error.message);
      return data.id;
    },
    async markFailed(id, message) {
      await admin.from("db_backups").update({ status: "failed", message, finished_at: new Date().toISOString() }).eq("id", id);
    },
    async dispatch(requestId) {
      const token = Deno.env.get("GITHUB_TOKEN");
      if (!token) throw new Error("مفتاح GitHub غير مضبوط في إعدادات الدالة");
      const res = await ghFetch(`${ghApi}/repos/${repo}/actions/workflows/db-backup.yml/dispatches`, {
        method: "POST",
        headers: {
          Authorization: `Bearer ${token}`,
          Accept: "application/vnd.github+json",
          "X-GitHub-Api-Version": "2022-11-28",
          "User-Agent": "noon-smart-cost-catalog",
        },
        body: JSON.stringify({ ref: "main", inputs: { request_id: String(requestId) } }),
      });
      if (res.status !== 204) throw new Error(`GitHub رد بـ ${res.status}`);
    },
  })
);
