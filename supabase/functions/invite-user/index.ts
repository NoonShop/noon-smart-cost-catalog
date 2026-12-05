// Supabase Edge Function: invite-user
// Uses only the keys Supabase gives every function (SUPABASE_URL, SUPABASE_ANON_KEY, SUPABASE_SERVICE_ROLE_KEY);
// no extra secret. The invitation email goes through the project's Auth email settings (SMTP).
import { createClient } from "npm:@supabase/supabase-js@2";
import { handle } from "./handler.ts";

const url = Deno.env.get("SUPABASE_URL")!;
const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });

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
    async findAccount(email) {
      const { data } = await admin.from("profiles").select("id").ilike("email", email.replace(/[%_\\]/g, "\\$&")).limit(1);
      const id = data?.[0]?.id;
      if (!id) return null;
      const { data: u } = await admin.auth.admin.getUserById(id);
      return { id, accepted: !!(u?.user?.last_sign_in_at) };
    },
    async invite(email, fullName) {
      const { data, error } = await admin.auth.admin.inviteUserByEmail(email, {
        data: fullName ? { full_name: fullName } : undefined,
      });
      if (error || !data.user) throw new Error(error?.message ?? "no user returned");
      return data.user.id;
    },
    async inviteLink(email, fullName) {
      const options = fullName ? { data: { full_name: fullName } } : undefined;
      let r = await admin.auth.admin.generateLink({ type: "invite", email, options });
      if (r.error && /already/i.test(r.error.message)) {
        // invited before but never opened: a sign-in link does the same job
        r = await admin.auth.admin.generateLink({ type: "magiclink", email });
      }
      if (r.error || !r.data.user) throw new Error(r.error?.message ?? "no link returned");
      return { userId: r.data.user.id, link: r.data.properties.action_link };
    },
    async grant(row) {
      const { data: before } = await admin.from("profiles").select("role, active, permissions").eq("id", row.userId).maybeSingle();
      const patch: Record<string, unknown> = {
        role: row.role, active: true, permissions: row.permissions,
        invited_by: row.invitedBy, invited_at: new Date().toISOString(), updated_at: new Date().toISOString(),
      };
      if (row.fullName) patch.full_name = row.fullName;
      const { error } = await admin.from("profiles").update(patch).eq("id", row.userId);
      if (error) throw new Error(error.message);
      await admin.from("user_access_log").insert({
        user_id: row.userId, email: row.email, action: row.action, changed_by: row.invitedBy,
        old_value: before ?? null,
        new_value: { role: row.role, active: true, permissions: row.permissions },
      });
    },
  })
);
