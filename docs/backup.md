# النسخة الاحتياطية لقاعدة البيانات

## بتشتغل إزاي
- **الميعاد:** كل يوم الساعة 11:31 بالليل بتوقيت مصر، من غير ما حد يعمل حاجة.
  - **من الموقع:** المدير يقدر يعمل نسخة في أي وقت من لوحة المتابعة ← **نسخة احتياطية الآن**.
  - **من GitHub:** Actions ← **Database backup** ← Run workflow.
- **اللي بيتحفظ:** كل جداول الموقع (`public`)، ومستخدمين الموقع وصلاحياتهم (`auth`)، وكشف الملفات المرفوعة (`storage`)، وبيانات متابعة الأجهزة «رقيب» (`monitor`: الدقايق والأحداث والتنبيهات والإعدادات). صور لقطات الشاشة نفسها مش جوه النسخة، لأنها ملفات على السيرفر وبتتمسح لوحدها بعد مدة الاحتفاظ.
- **الملفات المرفوعة نفسها** (صور البطاقات والعقود والـ CV ومرفقات الطلبات) في ملف تاني مشفّر بنفس الباسورد: `hr-files-....tar.gz.gpg`، في فولدر `files` على Drive (آخر 7) وفي Artifacts. لو الجزء ده فشل، نسخة قاعدة البيانات بتكمل عادي ورسالة النسخة في الموقع بتقول.
- **التشفير:** النسخة بتتشفّر بـ AES-256 بالباسورد اللي في Secret اسمه `BACKUP_PASSPHRASE`، قبل ما تطلع من GitHub. من غير الباسورد ده محدش يقدر يفتحها.
- **Google Drive (targetline01@gmail.com):** فولدر **Noon Catalog Backups**:
  - `daily`: آخر 7 نسخ يومية، والأقدم بيتمسح لوحده.
  - `weekly`: آخر نسخة يوم جمعة بس، وكل جمعة النسخة الجديدة بتحل مكان القديمة.
- **GitHub:** كل نسخة بتفضل 7 أيام في Actions ← Database backup ← التشغيلة ← **Artifacts**.
- **في الموقع:** لوحة المتابعة بتعرض آخر نسخة اتعملت إمتى، وحجمها، واترفعت على Drive ولا لأ.

⚠️ **باسورد التشفير لازم يكون محفوظ عندك برّه GitHub**، في مدير باسوردات أو ورقة في مكان آمن. لو ضاع، النسخ كلها مش هتتفتح.

## الإعدادات (مرة واحدة)
| الـ Secret في GitHub | لازمته |
|---|---|
| `BACKUP_PASSPHRASE` | باسورد التشفير |
| `GDRIVE_TOKEN` | ربط Google Drive. بيتعمل بأمر `rclone authorize "drive"` على أي جهاز، وتسجّل دخول بحساب الـ Drive |
| `SUPABASE_ACCESS_TOKEN` | عشان GitHub ينشر دالة زرار الموقع (`backup-now`) على Supabase |

لو `GDRIVE_TOKEN` بطّل يشتغل، يعني الموقع هيقول «على GitHub بس»، اعمله تاني بنفس الأمر وحدّث الـ Secret.

## الاسترجاع (لو حصلت مشكلة)
محتاج جهاز عليه PostgreSQL client (`pg_restore`) و`gpg`.

1. نزّل الملف `noon-catalog-....dump.gpg` من Google Drive، أو من Artifacts على GitHub وفك ضغطه.
2. فك التشفير، وهيطلب منك باسورد التشفير:
   ```
   gpg --output noon-catalog.dump --decrypt noon-catalog-YYYY-MM-DD_HHMM.dump.gpg
   ```
3. شوف محتواه من غير ما تغيّر أي حاجة:
   ```
   pg_restore --list noon-catalog.dump
   ```
4. استرجع جداول الموقع. ⚠️ **ده بيكتب على البيانات اللي موجودة**، فاعمله على مشروع Supabase جديد أو بعد ما تتأكد:
   ```
   pg_restore --dbname "رابط قاعدة البيانات" --no-owner --no-privileges --schema=public --clean --if-exists noon-catalog.dump
   ```
   مستخدمين الموقع (`auth`) والملفات (`storage`) بيترجعوا بنفس الطريقة، بس على مشروع Supabase جديد بس.
   بيانات «رقيب» بترجع بنفس الأمر مع `--schema=monitor`.

### استرجاع الملفات المرفوعة
بعد ما ترجّع قاعدة البيانات (ومعاها `storage`)، على السيرفر:
```
gpg --output hr-files.tar.gz --decrypt hr-files-YYYY-MM-DD_HHMM.tar.gz.gpg
cd /opt/noon-catalog/supabase
docker compose exec -T storage sh -c 'cd "${FILE_STORAGE_BACKEND_PATH:-/var/lib/storage}" && tar -xzf -' < hr-files.tar.gz
```
