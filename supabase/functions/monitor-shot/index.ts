// Supabase Edge Function: monitor-shot («رقيب» screenshots for the dashboard). See handler.ts.
// Uses only the keys Supabase gives every function (SUPABASE_URL, SUPABASE_ANON_KEY, SUPABASE_SERVICE_ROLE_KEY).
import { createClient } from "npm:@supabase/supabase-js@2";
import { handle } from "./handler.ts";

const BUCKET = "monitor-shots";
const url = Deno.env.get("SUPABASE_URL")!;
const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });

Deno.serve((req) =>
  handle(req, {
    async open(authHeader, id, full) {
      // the viewer's own token: the database decides what they may see
      const asViewer = createClient(url, anonKey, {
        global: { headers: { Authorization: authHeader } },
        auth: { persistSession: false, autoRefreshToken: false },
      });
      const { data, error } = await asViewer.rpc("monitor_shot_open", { p_id: id, p_full: full });
      return { path: typeof data === "string" ? data : null, error: error ? { code: error.code, message: error.message } : null };
    },
    async download(path) {
      const { data, error } = await admin.storage.from(BUCKET).download(path);
      if (error || !data) return null;
      return new Uint8Array(await data.arrayBuffer());
    },
  })
);
