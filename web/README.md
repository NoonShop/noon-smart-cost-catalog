# Web UI

واجهة عربية (RTL) — React + Vite، متصلة بـ Supabase مباشرة. كل التعديلات بتمر على دوال قاعدة البيانات اللي بتتحقق من الصلاحية وتطبق قواعد العمل.

## الصفحات
| الصفحة | المسار | مين يشوفها |
|---|---|---|
| لوحة المتابعة | `#/` | الكل |
| الكتالوج (بحث وفلاتر) | `#/catalog` | الكل |
| تفاصيل المنتج + التعديل اليدوي + السجل | `#/product/<SKU>` | الكل (التعديل: محرر/مدير) |
| مراجعة التكلفة | `#/review` | الكل |
| استيراد كتالوج Noon (xlsx / csv) | `#/import` | محرر/مدير |
| التقارير والتصدير (Excel) | `#/exports` | الكل |
| الإعدادات (المشترين، المستخدمين) | `#/settings` | الكل (التعديل: مدير) |

## التشغيل محليًا
```bash
cd web
npm install
npm run dev          # على Supabase الحقيقي
npm run build        # النسخة اللي بتتنشر (dist/)
```

## الاختبار
```bash
npm run build:mock               # نفس الواجهة ببيانات تجريبية في الذاكرة
python3 test/ui_test.py          # يفتح كل صفحة في Chrome ويجرب التعديل والاستيراد والتصدير والصلاحيات
```

## النشر (Cloudflare Pages)
- Root directory: `web`
- Build command: `npm run build`
- Output directory: `dist`
- Environment variable: `NODE_VERSION = 22`

`src/config.js` فيه رابط Supabase والمفتاح العام (publishable) — ده مفتاح مخصص للمتصفح، والحماية من صلاحيات الصفوف (RLS) في قاعدة البيانات.
