// push-send: يبعت إشعارات الجرس اللي لسه مااتبعتتش للموبايلات والكمبيوترات اللي وافقت.
//   GET  → المفتاح العام (المتصفح محتاجه عشان يشترك)
//   POST → يبعت اللي مستني (أي حد داخل أو السيرفر بمفتاح الخدمة؛ مابيبعتش غير الإشعارات بتاعة أصحابها)
import { sendPush, type Subscription, type VapidKeys } from "./webpush.ts";

export interface Pending { id: number; user_id: string; title: string; body: string | null; link: string | null; key: string; n: number }
export interface Deps {
  allowed(authHeader: string | null): Promise<boolean>;
  keys(): Promise<VapidKeys>;                         // بيعملها أول مرة
  pending(): Promise<Pending[]>;
  subs(userIds: string[]): Promise<(Subscription & { id: number; user_id: string })[]>;
  markPushed(ids: number[]): Promise<void>;
  dropSub(id: number): Promise<void>;
  okSub(id: number): Promise<void>;
  send(sub: Subscription, data: unknown, keys: VapidKeys): Promise<number>;
}

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
};
const json = (status: number, body: unknown) => new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

export async function handle(req: Request, deps: Deps): Promise<Response> {
  if (req.method === "OPTIONS") return new Response(null, { headers: cors });
  if (req.method === "GET") return json(200, { key: (await deps.keys()).publicKey });
  if (req.method !== "POST") return json(405, { ok: false });
  if (!(await deps.allowed(req.headers.get("Authorization")))) return json(401, { ok: false });
  const list = await deps.pending();
  if (!list.length) return json(200, { ok: true, sent: 0 });
  const keys = await deps.keys();
  const subs = await deps.subs([...new Set(list.map((p) => p.user_id))]);
  let sent = 0, dead = 0;
  for (const p of list) {
    for (const s of subs.filter((x) => x.user_id === p.user_id)) {
      try {
        const st = await deps.send(s, { title: p.title, body: p.body || "", link: p.link || "", tag: p.key, n: p.n }, keys);
        if (st === 404 || st === 410) { await deps.dropSub(s.id); dead++; }
        else if (st >= 200 && st < 300) { sent++; await deps.okSub(s.id); }
      } catch { /* اشتراك واحد بايظ مايوقفش الباقي */ }
    }
  }
  await deps.markPushed(list.map((p) => p.id));   // اتبعت مرة واحدة بس، حتى لو مفيش موبايل مشترك
  return json(200, { ok: true, sent, dead, notifications: list.length });
}

export { sendPush };
