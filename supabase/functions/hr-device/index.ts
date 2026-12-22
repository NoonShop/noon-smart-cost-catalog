// Supabase Edge Function: hr-device — البصمات من برنامج الكمبيوتر ومن أجهزة ZKTeco (ADMS).
// Secret: HR_DEVICE_TOKEN (نفس التوكن اللي في برنامج الكمبيوتر). اختياري: HR_DEVICE_SN.
import { createClient } from "npm:@supabase/supabase-js@2";
import { handle } from "./handler.ts";

const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false, autoRefreshToken: false },
});
const must = (r: { error: { message: string } | null }) => { if (r.error) throw new Error(r.error.message); };

// التوكن: من صفحة القواعد في الموقع (hr_device_config)، أو من HR_DEVICE_TOKEN لو متحط على السيرفر
let cached: { token: string | undefined; at: number } = { token: undefined, at: 0 };
async function deviceToken(): Promise<string | undefined> {
  const env = Deno.env.get("HR_DEVICE_TOKEN");
  if (env) return env;
  if (Date.now() - cached.at > 60_000) {
    const { data } = await admin.from("hr_device_config").select("token").eq("id", 1).maybeSingle();
    cached = { token: data?.token || undefined, at: Date.now() };
  }
  return cached.token;
}

// مين اتأخر / نسي يبصم: الأجهزة بتتصل كل كام ثانية، فبنسأل قاعدة البيانات مرة في الدقيقة بالكتير (وهي بتشيّك كل 4 دقايق)
let lastTick = 0;

Deno.serve(async (req) =>
  handle(req, {
    deviceToken: await deviceToken(),
    deviceSn: Deno.env.get("HR_DEVICE_SN") || undefined,
    async savePunches(rows) {
      must(await admin.from("hr_punches").upsert(rows, { onConflict: "device_sn,device_user_id,punched_at", ignoreDuplicates: true }));
    },
    async saveUsers(rows) {
      const now = new Date().toISOString();
      must(await admin.from("hr_device_users").upsert(rows.map((r) => ({ ...r, updated_at: now })), { onConflict: "device_sn,pin" }));
    },
    async touch(sn) {
      const now = new Date().toISOString();
      must(await admin.from("hr_settings").update({ device_last_seen: now }).eq("id", 1));
      if (sn) must(await admin.from("hr_devices").upsert({ serial: sn, last_seen: now }, { onConflict: "serial" }));
    },
    async usersSyncedAt(sn) {
      const { data } = await admin.from("hr_device_users").select("updated_at").eq("device_sn", sn).order("updated_at", { ascending: false }).limit(1);
      return data?.[0]?.updated_at ? new Date(data[0].updated_at).getTime() : 0;
    },
    now: () => Date.now(),
    async alerts() {
      if (Date.now() - lastTick < 60_000) return;
      lastTick = Date.now();
      const { data } = await admin.rpc("hr_attendance_tick");
      if (data === true) await admin.functions.invoke("push-send", { body: {} });   // يوصّلها للموبايلات على طول
    },
  })
);
