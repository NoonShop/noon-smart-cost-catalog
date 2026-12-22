# الاختبارات

كل اختبار، بيشتغل فين، وإزاي تشغّله على جهازك.

| الاختبار | بيتأكد من إيه | على GitHub |
|---|---|---|
| `db/run_tests.sh` | كل الـ migrations على قاعدة فاضية، وبعدها اختبارات `db/tests/1*_test.sql` | «Database tests» |
| `engine` (pytest) | مزامنة نون وOdoo والحسابات اللي بتشتغل على السيرفر | «tests» |
| `web/test/hr_engine.test.mjs` | قواعد الحضور والمرتب والسُلف (`node --test`) | «HR tests» |
| `web/test/e2e/run_hr.sh` | شاشات شؤون الموظفين في متصفح على قاعدة حقيقية: المرتبات، الحضور، صلاحيات الموظف، طلب ← موافقة ← اعتماد | «HR tests» |
| `supabase/functions/*/handler_test.ts` + `deno check` | منطق كل دالة سيرفر وأنواعها | «Server functions tests» |
| `web/test/e2e/run_functions.sh` | الدوال اللي الموقع بينادِيها شغالة بجد (Deno) على قاعدة حقيقية ومن الموقع نفسه: تحديث منتج من نون، أزرار «صحة النظام»، النسخة الاحتياطية، مزامنة Odoo، وإشعارات الموبايل (الاختبار بيفك تشفير الإشعار زي الموبايل بالظبط ويتأكد من توقيع VAPID) | «Server functions tests» |
| `web/test/ui_test.py`, `monitor_ui_test.py` | كل الشاشات على بيانات وهمية (`vite build --mode mock`) | «UI tests» |
| `web/test/e2e/run_screens.sh` | كل شاشة (حوالي 60) لخمس أدوار (أدمن، شؤون موظفين، موظف، محرر، مشرف) على قاعدة حقيقية متعبّية من كل `db/tests`، كمبيوتر وموبايل: مفيش خطأ JS ولا API ولا رسالة خطأ حمرا ولا صفحة واقفة على التحميل ولا صفحة أعرض من الموبايل | «UI tests» |
| `agent/` (cargo) | برنامج المراقبة على الكمبيوترات | «Raqeeb agent» |

## بيئة الاختبار الحقيقية (`web/test/e2e/stack.sh`)

- قاعدة مؤقتة من كل الـ migrations + ملف بيانات (`hr_seed.sql` أو `functions_seed.sql`، أو كل `db/tests` لاختبار الشاشات)، وPostgREST، ونسخة الموقع الحقيقية.
- `stack.py` بيقوم بدور Supabase: الدخول بأي باسورد للإيميلات اللي في الاختبار، و`/rest/v1` لـ PostgREST، و`/functions/v1/<اسم>` للدالة.
- `fakes.py` بيقوم بدور GitHub (بيسجّل كل workflow اتطلب تشغيله) وخدمات إشعارات الموبايل (بتسجّل كل إشعار وصل).
- الدوال بتشتغل بـ Deno زي السيرفر، وعنوان GitHub بيتغير بـ `GITHUB_API` (على السيرفر مش متحدد، فبيروح لـ GitHub الحقيقي).

تشغيل محلي (محتاج psql وnode وdeno وplaywright وcryptography للبايثون):

```bash
PGHOST=localhost PGUSER=... PGPASSWORD=... bash web/test/e2e/run_hr.sh
```

```bash
PGHOST=localhost PGUSER=... PGPASSWORD=... bash web/test/e2e/run_functions.sh
```

```bash
PGHOST=localhost PGUSER=... PGPASSWORD=... bash web/test/e2e/run_screens.sh
```
