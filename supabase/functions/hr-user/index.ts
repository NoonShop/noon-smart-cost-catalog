// Supabase Edge Function: hr-user — الـ HR بيعمل دخول لموظف أو يغيّر كلمة السر بتاعته.
import { createClient } from "npm:@supabase/supabase-js@2";
import { handle } from "./handler.ts";

const url = Deno.env.get("SUPABASE_URL")!;
const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false, autoRefreshToken: false } });
const must = (r: { error: { message: string } | null }) => { if (r.error) throw new Error(r.error.message); };

Deno.serve((req) =>
  handle(req, {
    async getUser(authHeader) {
      if (!authHeader) return null;
      const client = createClient(url, anonKey, { global: { headers: { Authorization: authHeader } }, auth: { persistSession: false } });
      const { data, error } = await client.auth.getUser();
      return error || !data.user ? null : { id: data.user.id };
    },
    async isHrManager(id) {
      const { data } = await admin.from("profiles").select("role, active, permissions").eq("id", id).maybeSingle();
      return !!data?.active && (data.role === "admin" || (data.role === "editor" && (data.permissions || []).includes("hr_manage")));
    },
    async roleOf(id) {
      const { data } = await admin.from("profiles").select("role").eq("id", id).maybeSingle();
      return data?.role ?? null;
    },
    async getEmployee(id) {
      const { data } = await admin.from("hr_employees").select("id, code, full_name, email, profile_id").eq("id", id).maybeSingle();
      return data;
    },
    async emailTaken(email) {
      const { data } = await admin.from("profiles").select("id").ilike("email", email.replace(/[%_\\]/g, "\\$&")).limit(1);
      return !!data?.length;
    },
    async createLogin(email, password, fullName) {
      const { data, error } = await admin.auth.admin.createUser({ email, password, email_confirm: true, user_metadata: { full_name: fullName } });
      if (error || !data.user) throw new Error(error?.message || "createUser failed");
      return data.user.id;
    },
    async setPassword(id, password) { must(await admin.auth.admin.updateUserById(id, { password, email_confirm: true })); },
    async activate(id, fullName) {
      must(await admin.from("profiles").update({ active: true, role: "viewer", full_name: fullName }).eq("id", id));
    },
    async link(employeeId, userId) { must(await admin.from("hr_employees").update({ profile_id: userId }).eq("id", employeeId)); },
    async log(row) { await admin.from("hr_audit_log").insert({ actor: row.actor, action: "set_login", details: row }); },
  })
);
