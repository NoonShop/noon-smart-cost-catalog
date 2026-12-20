// شؤون الموظفين بتستخدم نفس اتصال الموقع (src/lib/api.js)
import { supabaseClient } from '@api';
export const supabase = supabaseClient;

// Supabase بيرجع 1000 صف بالكتير في المرة، فبنجيب على دفعات
export async function fetchAll(build) {
  const out = []; const size = 1000;
  for (let i = 0; ; i += size) {
    const { data, error } = await build().range(i, i + size - 1);
    if (error) throw error;
    out.push(...data);
    if (data.length < size) break;
  }
  return out;
}
export async function must(q) { const { data, error } = await q; if (error) throw error; return data; }
export async function audit(actor, action, details) { await supabase.from('hr_audit_log').insert({ actor, action, details }); }
