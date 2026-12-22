// "hr-device": أجهزة البصمة بتبعت البصمات هنا، بطريقتين:
//   1. برنامج الكمبيوتر (agent/hr-fingerprint):  POST .../hr-device/punches   (Header X-Device-Token)
//      Body: {"device_sn":"ABC","punches":[{"user_id":"12","time":"2026-12-19 09:04:00"}],"users":[{"pin":"12","name":"Ahmed"}]}
//   2. الجهاز نفسه بنظام ZKTeco ADMS (Cloud Server):  /iclock/cdata  و /iclock/getrequest
//      (Caddy بيحوّل /iclock/* على الدالة دي، لأن الجهاز مابيعرفش يبعت غير على /iclock)
// Pure logic with injected dependencies so it can be tested without Supabase.

export interface Punch { device_sn: string; device_user_id: string; punched_at: string; source: string }
export interface Deps {
  deviceToken: string | undefined;
  deviceSn: string | undefined;            // optional: accept only this device on ADMS
  savePunches(rows: Punch[]): Promise<void>;
  saveUsers(rows: { device_sn: string; pin: string; name: string | null }[]): Promise<void>;
  touch(sn: string): Promise<void>;
  usersSyncedAt(sn: string): Promise<number>;   // ms, 0 = never
  now(): number;
  alerts?(): Promise<void>;                     // تنبيهات الحضور: بتتشيّك مع اتصال الجهاز (0119)
}

const text = (t: string, status = 200) => new Response(t, { status, headers: { "Content-Type": "text/plain" } });
const json = (status: number, body: unknown) => new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

export function normTime(t: unknown): string | null {
  if (!t) return null;
  const m = String(t).trim().match(/^(\d{4})[-/](\d{1,2})[-/](\d{1,2})[ T](\d{1,2}):(\d{2})(?::(\d{2}))?/);
  if (!m) return null;
  const p = (n: string) => n.padStart(2, "0");
  return `${m[1]}-${p(m[2])}-${p(m[3])}T${p(m[4])}:${m[5]}:${m[6] ? p(m[6]) : "00"}`;
}

function cleanPunches(rows: unknown[], sn: string, source: string): Punch[] {
  const out: Punch[] = [];
  for (const r of rows as Record<string, unknown>[]) {
    const pin = String(r.user_id ?? r.device_user_id ?? "").trim();
    const at = normTime(r.time ?? r.punched_at);
    if (pin && at) out.push({ device_sn: sn, device_user_id: pin, punched_at: at, source });
  }
  return out;
}

async function save(deps: Deps, rows: Punch[]) {
  for (let i = 0; i < rows.length; i += 500) await deps.savePunches(rows.slice(i, i + 500));
}

export async function handle(req: Request, deps: Deps): Promise<Response> {
  let touched = false;
  const res = await route(req, { ...deps, touch: async (sn) => { await deps.touch(sn); touched = true; } });
  // التنبيهات عمرها ما توقف استقبال البصمات
  if (touched && deps.alerts) { try { await deps.alerts(); } catch { /* المرة الجاية */ } }
  return res;
}

async function route(req: Request, deps: Deps): Promise<Response> {
  const url = new URL(req.url);
  const parts = url.pathname.split("/").filter(Boolean);
  const at = parts.indexOf("hr-device");
  const rest = (at >= 0 ? parts.slice(at + 1) : parts).join("/");

  // ---------- برنامج الكمبيوتر ----------
  if (rest === "punches") {
    if (req.method !== "POST") return json(405, { error: "POST only" });
    if (!deps.deviceToken || req.headers.get("X-Device-Token") !== deps.deviceToken) return json(401, { error: "unauthorized" });
    let body: Record<string, unknown> = {};
    try { body = await req.json(); } catch { /* empty */ }
    const sn = String(body.device_sn ?? "").trim();
    const rows = cleanPunches(Array.isArray(body.punches) ? body.punches : [], sn, "device");
    await save(deps, rows);
    const users = (Array.isArray(body.users) ? body.users : []) as Record<string, unknown>[];
    const urows = users.map((u) => ({ device_sn: sn, pin: String(u.pin ?? u.user_id ?? "").trim(), name: String(u.name ?? "").trim() || null }))
      .filter((u) => u.pin);
    if (sn && urows.length) await deps.saveUsers(urows);
    await deps.touch(sn);
    return json(200, { ok: true, received: rows.length, users: urows.length });
  }

  // ---------- ADMS (الجهاز نفسه) ----------
  if (rest.startsWith("iclock")) {
    const path = rest.slice("iclock".length).replace(/^\//, "");
    const sn = url.searchParams.get("SN") ?? "";
    if (deps.deviceSn && sn && sn !== deps.deviceSn) return text("ERROR");
    if (path === "cdata" && req.method === "GET") {
      return text([
        `GET OPTION FROM: ${sn}`, "ATTLOGStamp=None", "OPERLOGStamp=9999", "ATTPHOTOStamp=None",
        "ErrorDelay=30", "Delay=10", "TransTimes=00:00;14:05", "TransInterval=1",
        "TransFlag=TransData AttLog", "TimeZone=2", "Realtime=1", "Encrypt=None",
      ].join("\n"));
    }
    if (path === "cdata" && req.method === "POST") {
      const table = url.searchParams.get("table");
      const body = await req.text();
      if (table === "ATTLOG") {
        const rows = cleanPunches(body.split(/\r?\n/).filter(Boolean).map((l) => {
          const [pin, time] = l.split("\t");
          return { user_id: pin, time };
        }), sn, "device");
        await save(deps, rows);
        await deps.touch(sn);
        return text(`OK: ${rows.length}`);
      }
      if (table === "OPERLOG" || table === "USERINFO") {
        // بيانات الموظفين على الجهاز: USER PIN=2\tName=Ahmed\t...
        const users = body.split(/\r?\n/).filter((l) => /PIN=/.test(l)).map((l) => {
          const f: Record<string, string> = {};
          for (const kv of l.replace(/^USER\s+/, "").split("\t")) {
            const i = kv.indexOf("=");
            if (i > 0) f[kv.slice(0, i).trim()] = kv.slice(i + 1);
          }
          return { device_sn: sn, pin: (f.PIN ?? "").trim(), name: (f.Name ?? "").trim() || null };
        }).filter((u) => u.pin);
        if (sn && users.length) await deps.saveUsers(users);
        await deps.touch(sn);
        return text(`OK: ${users.length}`);
      }
      await deps.touch(sn);
      return text("OK");
    }
    if (path === "getrequest") {
      await deps.touch(sn).catch(() => {});
      // نطلب من الجهاز أسماء الموظفين اللي عليه، مرة كل 6 ساعات
      try {
        const last = await deps.usersSyncedAt(sn);
        if (sn && deps.now() - last > 6 * 3600 * 1000) return text(`C:${Math.floor(deps.now() / 1000) % 100000}:DATA QUERY USERINFO`);
      } catch { /* نكمل عادي */ }
      return text("OK");
    }
    return text("OK");
  }
  return json(404, { error: "not found" });
}
