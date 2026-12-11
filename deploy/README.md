# النقل على السيرفر بتاعنا

كل حاجة بتتنقل من Supabase Cloud و Cloudflare على سيرفر واحد عندنا، والنشر بيتم من GitHub تلقائي.

## الشكل النهائي

```
                 https://<الدومين>
                        │
                   Caddy (HTTPS تلقائي)
          ┌─────────────┴──────────────┐
   الموقع (web/dist)        /auth /rest /functions → Supabase (Docker على نفس السيرفر)
                                                         │
                                         PostgreSQL ← 127.0.0.1 بس (مقفولة على الإنترنت)
                                                         ▲
             GitHub Actions (المزامنة، الإشعارات، النسخ الاحتياطي) ── نفق SSH
```

- **Supabase نسخة الاستضافة الذاتية الرسمية**: نفس تسجيل الدخول، ونفس الصلاحيات (RLS)، ونفس الدوال. الكود ما اتغيرش.
- **قاعدة البيانات مش مفتوحة على الإنترنت.** مهام GitHub بتوصلها من خلال نفق SSH (`.github/actions/server-db-tunnel`).
- **المهام المجدولة فاضلة على GitHub Actions** زي ما هي، والفرق الوحيد إن `DATABASE_URL` هيشاور على السيرفر.

## المطلوب في السيرفر

- Ubuntu 22.04 أو 24.04 (أو Debian 12)، و**4 GB رام على الأقل**، و40 GB مساحة
- دومين أو ساب دومين (مثلًا `catalog.example.com`)، وسجل **A** بيشاور على IP السيرفر

## الخطوات

### 1) تجهيز السيرفر (مرة واحدة)
ادخل على السيرفر بـ SSH وشغّل:
```bash
curl -fsSL https://raw.githubusercontent.com/NoonShop/noon-smart-cost-catalog/main/deploy/server-setup.sh -o server-setup.sh
```
```bash
sudo bash server-setup.sh catalog.example.com
```
(حط الدومين بتاعك بدل `catalog.example.com`.)

السكريبت هيعمل الآتي:
- يسطّب Docker و Supabase
- يولّد كل المفاتيح وكلمات السر
- يعمل مستخدم `deploy` خاص بـ GitHub
- يقفل الفايروول على البورتات 22 و 80 و 443 بس

وفي الآخر هيطبعلك القيم اللي هتحطها في GitHub.

### 2) الإعدادات في GitHub
افتح **Settings → Secrets and variables → Actions**.

| النوع | الاسم | القيمة |
|---|---|---|
| Variable | `SITE_DOMAIN` | الدومين |
| Variable | `SERVER_ANON_KEY` | من مخرجات السكريبت |
| Secret | `SERVER_HOST` | IP السيرفر |
| Secret | `SERVER_USER` | `deploy` |
| Secret | `SERVER_SSH_KEY` | ناتج `sudo cat /opt/noon-catalog/github-deploy-key` على السيرفر |
| Secret | `SERVER_KNOWN_HOSTS` | من مخرجات السكريبت |
| Secret | `SERVER_DATABASE_URL` | `postgresql://postgres:<POSTGRES_PASSWORD>@127.0.0.1:15432/postgres` (السكريبت بيطبعه) |
| Secret | `OLD_DATABASE_URL` | نفس قيمة `DATABASE_URL` الحالية (بتاعة Supabase Cloud) |
| Secret | `FUNCTIONS_GITHUB_TOKEN` | Fine-grained token على الريبو ده بصلاحية **Actions: Read and write**. أزرار الموقع (تحديث، نسخة احتياطية) بتستخدمه |

إعدادات `SMTP_*` الموجودة عندكم بتتبعت للسيرفر تلقائي، عشان إيميلات الدعوة واسترجاع كلمة السر.

### 3) أول نشر
**Actions → Deploy to server → Run workflow**

بعدها افتح `https://<الدومين>`. المفروض الموقع يفتح، لكن من غير بيانات لسه.

### 4) نقل البيانات (مرة واحدة)
**Actions → Move data to server (one time) → Run workflow** واكتب `MOVE`.

الخطوة دي بتنسخ المستخدمين (بنفس كلمات السر) وكل جداول `public` بتاريخها. ملخص التشغيلة بيقارن عدد الصفوف في كل جدول بين Supabase والسيرفر.

> الأفضل تعمل الخطوة دي في وقت مفيهوش شغل، لأن أي تعديل يحصل على Supabase بعدها مش هيتنقل.

### 5) التحويل النهائي
1. غيّر Secret اسمه `DATABASE_URL` لنفس قيمة `SERVER_DATABASE_URL`. من اللحظة دي كل المهام (المزامنة، الإشعارات، النسخ الاحتياطي) هتشتغل على السيرفر.
2. شغّل **Deploy to server** تاني، وجرّب تسجيل الدخول وزرار التحديث.
3. بلّغ الفريق بالرابط الجديد. هيحتاجوا يسجلوا دخول تاني مرة واحدة.
4. سيب Supabase Cloud و Cloudflare شغالين كام يوم احتياطي، وبعدين اقفلهم.

## بعد كده
- **أي push على `main`** فيه تعديل في `web/` أو `supabase/functions/` أو `deploy/` بيتنشر على السيرفر لوحده.
- **Migration جديدة:** نفس الطريقة القديمة، **Actions → Apply database migration**، وهتشتغل على السيرفر من خلال النفق.
- **لوحة Supabase (Studio):** مقفولة على الإنترنت. عشان تفتحها، شغّل الأمر ده من جهازك:
  ```bash
  ssh -L 3000:127.0.0.1:3000 deploy@<IP السيرفر>
  ```
  وبعدها افتح `http://localhost:3000`.
- **الحالة واللوجات على السيرفر:**
  ```bash
  cd /opt/noon-catalog/supabase && docker compose ps
  ```
  ```bash
  cd /opt/noon-catalog/supabase && docker compose logs -f --tail=100 caddy auth functions
  ```
- **النسخ الاحتياطي** فاضل زي ما هو: كل يوم على Google Drive بنفس الـ workflow.

## لو حاجة باظت أثناء نقل البيانات
الـ workflow بيرفض يشتغل لو السيرفر فيه بيانات. عشان تبدأ من الصفر، شغّل على السيرفر (ده بيمسح قاعدة بيانات السيرفر بس، Supabase Cloud مش بيتلمس):
```bash
cd /opt/noon-catalog/supabase && docker compose down && sudo rm -rf volumes/db/data && docker compose up -d
```
وبعدين شغّل **Move data to server** تاني.
