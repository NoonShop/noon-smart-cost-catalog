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

- Ubuntu 22.04 أو 24.04 (أو Debian 12)، وفيه **حوالي 2 GB رام فاضية**، و10 GB مساحة
- دومين أو ساب دومين، وسجل **A** بيشاور على IP السيرفر

### نوعين سيرفر، والسكريبت بيعرف لوحده هو أنهي واحد
- **سيرفر لوحده:** Caddy بياخد البورتات 80 و 443 ويطلّع شهادة HTTPS بنفسه، والفايروول بيتقفل على 22 و 80 و 443.
- **سيرفر مشترك عليه HestiaCP**:
  - Hestia بتفضل ماسكة البورتات 80 و 443 والمواقع والإيميلات والفايروول، ومفيش حاجة منهم بتتلمس.
  - السكريبت بيضيف الدومين في Hestia بقالب اسمه `noon-catalog`، والقالب بيوصّل الدومين بالكتالوج على `127.0.0.1:8090`.
  - شهادة Let's Encrypt بتتطلب من Hestia نفسها.

### في الحالتين
- **Swap بـ 4 GB:** بيتعمل لو السيرفر مفيهوش.
- **الأجزاء اللي بتشتغل:** قاعدة البيانات، وتسجيل الدخول، والـ API، والدوال بس.
- **حد أقصى للرام:** كل جزء له حد. لو حصل ضغط، الكتالوج هو اللي يبطّأ، مش باقي السيرفر.

## الخطوات

### 1) تجهيز السيرفر (مرة واحدة)
ادخل على السيرفر بـ SSH وشغّل:
```bash
curl -fsSL https://raw.githubusercontent.com/NoonShop/noon-smart-cost-catalog/main/deploy/server-setup.sh -o server-setup.sh
```
```bash
sudo bash server-setup.sh system.example.com
```

السكريبت هيعمل الآتي:
- يسطّب Supabase
- يولّد كل المفاتيح وكلمات السر
- يعمل مستخدم `deploy` خاص بـ GitHub
- يجهّز الدومين

وفي الآخر هيطبعلك القيم اللي هتحطها في GitHub.

لو حاجة مشغولة على السيرفر، زي بورت أو حاويات بنفس الأسماء، السكريبت بيقف من غير ما يغيّر حاجة.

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
| Secret | `FUNCTIONS_GITHUB_TOKEN` | Fine-grained token على الريبو ده بصلاحية **Actions: Read and write** و**Contents: Read-only** (السيرفر بينزّل بيها تحديثات «رقيب» من الـ Releases). أزرار الموقع (تحديث، نسخة احتياطية) بتستخدمه |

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
- **لوحة Supabase (Studio):** مطفية عشان توفر رام، ومقفولة على الإنترنت. عشان تفتحها:
  1. شغّلها على السيرفر:
     ```bash
     cd /opt/noon-catalog/supabase && docker compose --profile studio up -d
     ```
  2. من جهازك، افتح نفق SSH:
     ```bash
     ssh -L 3010:127.0.0.1:3010 root@<IP السيرفر>
     ```
  3. افتح `http://localhost:3010`.
  4. لما تخلص، اقفلها تاني:
     ```bash
     cd /opt/noon-catalog/supabase && docker compose stop studio meta
     ```
- **الحالة واللوجات على السيرفر:**
  ```bash
  cd /opt/noon-catalog/supabase && docker compose ps
  ```
  ```bash
  cd /opt/noon-catalog/supabase && timeout 300 docker compose logs -f --tail=100 caddy auth functions
  ```
- **النسخ الاحتياطي** فاضل زي ما هو: كل يوم على Google Drive بنفس الـ workflow.

## لو حاجة باظت أثناء نقل البيانات
الـ workflow بيرفض يشتغل لو السيرفر فيه بيانات. عشان تبدأ من الصفر، شغّل على السيرفر (ده بيمسح قاعدة بيانات السيرفر بس، Supabase Cloud مش بيتلمس):
```bash
cd /opt/noon-catalog/supabase && docker compose down && sudo rm -rf volumes/db/data && docker compose up -d
```
وبعدين شغّل **Move data to server** تاني.
