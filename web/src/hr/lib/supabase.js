// شؤون الموظفين بتستخدم نفس اتصال الموقع (src/lib/api.js)
import { supabaseClient } from '@api';
export const supabase = supabaseClient;

// كل طلب قراءة له مهلة. لو علّق أو النت قطع بيتجرب مرة تانية، وبعدها بيرجع خطأ واضح بدل ما الصفحة تفضل «بيحمّل».
export const WAIT = 20000;
const NET = 'السيستم مش بيرد دلوقتي. اتأكد من النت وجرّب تاني.';
const retryable = (r) => r.error && (r.status === 0 || r.status >= 502 || /Failed to fetch|NetworkError|Load failed/i.test(r.error.message || ''));
async function once(build, wait) {
  const c = new AbortController(); let t;
  const late = new Promise((ok) => { t = setTimeout(() => { ok({ data: null, status: 0, error: new Error(NET) }); c.abort(); }, wait); });
  try {
    const q = build();
    return await Promise.race([typeof q.abortSignal === 'function' ? q.abortSignal(c.signal) : q, late]);
  } catch (e) { return { data: null, status: 0, error: e }; } finally { clearTimeout(t); }
}
// قراءة بس: بتتعاد لوحدها، فماتتستخدمش في الحفظ
export async function ask(build, wait = WAIT) {
  let r = await once(build, wait);
  if (retryable(r)) r = await once(build, wait);
  if (retryable(r)) throw new Error(NET);
  return r;
}
export async function read(build) { const { data, error } = await ask(build); if (error) throw error; return data; }

// Supabase بيرجع 1000 صف بالكتير في المرة: أول دفعة، ولو طلعت مليانة الباقي 6 دفعات سوا.
// لازم build يكون مترتب بحاجة مابتتكررش (id في الآخر)، وإلا صف يتكرر وصف يقع بين الدفعات.
export async function fetchAll(build) {
  const size = 1000; const page = (n) => read(() => build().range(n * size, (n + 1) * size - 1));
  const out = [...await page(0)]; if (out.length < size) return out;
  for (let n = 1; ; n += 6) {
    const got = await Promise.all([0, 1, 2, 3, 4, 5].map((k) => page(n + k)));
    for (const g of got) for (const row of g) out.push(row);
    if (got.some((g) => g.length < size)) return out;
  }
}
export async function must(q) { const { data, error } = await q; if (error) throw error; return data; }
export async function audit(actor, action, details) { await supabase.from('hr_audit_log').insert({ actor, action, details }); }
