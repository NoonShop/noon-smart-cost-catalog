# Engine (Python)

المحرك يقرأ من Odoo فقط ويكتب النتائج في قاعدة البيانات عبر دوالها (لا يحسب التكلفة بنفسه).

| الملف | الدور |
|---|---|
| `noon_catalog/odoo_client.py` | عميل Odoo للقراءة فقط (JSON-RPC لـ Odoo ≤ 18، JSON-2 لـ Odoo 19+). أي طريقة خارج `fields_get / search_read / search_count` مرفوضة في الكود |
| `noon_catalog/discovery.py` | فحص Odoo: الإصدار، الحقول الفعلية، حقل المشتري، أماكن الباركود، شكل سطور طلبات الشراء، المشترين ومطابقتهم مع فريق Noon |
| `noon_catalog/db.py` | الاتصال المباشر بـ PostgreSQL |
| `noon_catalog/config.py` | الإعدادات من متغيرات البيئة فقط |
| `tests/` | اختبارات بخادم Odoo وهمي (Odoo 17 / 18 / 19) |

## المتغيرات المطلوبة (GitHub Secrets)

| الاسم | القيمة |
|---|---|
| `ODOO_URL` | رابط Odoo، مثل `https://company.odoo.com` |
| `ODOO_DB` | اسم قاعدة بيانات Odoo |
| `ODOO_LOGIN` | بريد/اسم دخول مستخدم الـ API |
| `ODOO_API_KEY` | مفتاح API للمستخدم |
| `DATABASE_URL` | رابط الاتصال بقاعدة البيانات (Supabase → Connect → Session pooler) |
| `ODOO_PROTOCOL` | اختياري: `jsonrpc` أو `json2` لفرض بروتوكول معين |

## التشغيل

```bash
cd engine
pip install -r requirements.txt pytest
python -m pytest -q                 # الاختبارات
python -m noon_catalog.discovery    # الفحص (يحتاج المتغيرات أعلاه)
```

تقرير الفحص الكامل يُحفظ في جدول `odoo_discovery_reports` (للمدير فقط)، وملخص بدون أسعار يظهر في صفحة التشغيل على GitHub.
