// Supabase Edge Function: manage-user — the admin edits an account (name, email, new password) or deletes a
// switched-off one. Uses only the keys Supabase gives every function.
import { createClient } from "npm:@supabase/supabase-js@2";
import { handle } from "./handler.ts";

const url = Deno.env.get("SUPABASE_URL")!;
const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
const must = (r: { error: { message: string } | null }) => { if (r.error) throw new Error(r.error.message); };

Deno.serve((req) =>
  handle(req, {
    async getUser(authHeader) {
      if (!authHeader) return null;
      const client = createClient(url, anonKey, { global: { headers: { Authorization: authHeader } }, auth: { persistSession: false } });
      const { data, error } = await client.auth.getUser();
      return error || !data.user ? null : { id: data.user.id };
    },
    async getProfile(id) {
      const { data } = await admin.from("profiles").select("role, active").eq("id", id).maybeSingle();
      return data;
    },
    async getTarget(id) {
      const { data } = await admin.from("profiles").select("id, email, active, full_name").eq("id", id).maybeSingle();
      return data;
    },
    async emailTaken(email, exceptId) {
      const { data } = await admin.from("profiles").select("id").ilike("email", email.replace(/[%_\\]/g, "\\$&")).neq("id", exceptId).limit(1);
      return !!data?.length;
    },
    // email_confirm: an invite never opened can sign in with this password too
    async setPassword(id, password) { must(await admin.auth.admin.updateUserById(id, { password, email_confirm: true })); },
    async setEmail(id, email) {
      must(await admin.auth.admin.updateUserById(id, { email, email_confirm: true }));
      must(await admin.from("profiles").update({ email }).eq("id", id));
    },
    async setName(id, name) {
      must(await admin.auth.admin.updateUserById(id, { user_metadata: { full_name: name } }));
      must(await admin.from("profiles").update({ full_name: name }).eq("id", id));
    },
    async remove(id) {
      must(await admin.from("profiles").delete().eq("id", id));   // fails first if work is recorded under it
      must(await admin.auth.admin.deleteUser(id));
    },
    async log(row) {
      await admin.from("user_access_log").insert({ user_id: row.userId, email: row.email, action: "changed", changed_by: row.by,
        old_value: row.old ?? null, new_value: row.now });
    },
  })
);
