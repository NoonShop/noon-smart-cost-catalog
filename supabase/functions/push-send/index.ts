// Supabase Edge Function: push-send — إشعارات الموبايل (Web Push) للجرس.
import { createClient } from "npm:@supabase/supabase-js@2";
import { handle, sendPush } from "./handler.ts";
import { generateVapidKeys, type VapidKeys } from "./webpush.ts";

const url = Deno.env.get("SUPABASE_URL")!;
const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false }, db: { schema: "public" } });
const SUBJECT = Deno.env.get("PUSH_SUBJECT") || "mailto:noreply@becarestore.com";
let cached: VapidKeys | null = null;

Deno.serve((req) =>
  handle(req, {
    async allowed(h) {
      if (!h) return false;
      const token = h.replace(/^Bearer\s+/i, "");
      if (token === serviceKey) return true;
      const client = createClient(url, anonKey, { global: { headers: { Authorization: h } }, auth: { persistSession: false } });
      const { data, error } = await client.auth.getUser();
      return !error && !!data.user;
    },
    async keys() {
      if (cached) return cached;
      const { data } = await admin.rpc("push_keys_get");
      if (data) return (cached = data as VapidKeys);
      const k = await generateVapidKeys();
      const saved = await admin.rpc("push_keys_init", { p: k });   // لو اتنين عملوا في نفس اللحظة، الأول هو اللي بيفضل
      return (cached = (saved.data as VapidKeys) || k);
    },
    async pending() {
      const since = new Date(Date.now() - 2 * 3600_000).toISOString();
      const { data } = await admin.from("notifications").select("id, user_id, title, body, link, key, n")
        .is("pushed_at", null).is("resolved_at", null).gte("updated_at", since).order("id").limit(300);
      return data || [];
    },
    async subs(ids) {
      const { data } = await admin.from("push_subscriptions").select("id, user_id, endpoint, p256dh, auth").in("user_id", ids);
      return data || [];
    },
    async markPushed(ids) { await admin.from("notifications").update({ pushed_at: new Date().toISOString() }).in("id", ids); },
    async dropSub(id) { await admin.from("push_subscriptions").delete().eq("id", id); },
    async okSub(id) { await admin.from("push_subscriptions").update({ last_ok_at: new Date().toISOString() }).eq("id", id); },
    send: (sub, data, keys) => sendPush(sub, data, keys, SUBJECT),
  })
);
