@echo off
rem «رقيب» — تثبيت على جهاز موظف. شغّله وانت داخل بحساب مدير (Administrator).
rem محتاج ملف raqeeb-*.msi في نفس الفولدر، وكود التسجيل من لوحة رقيب (صالح 48 ساعة، لجهاز واحد).
chcp 65001 >nul
net session >nul 2>&1
if errorlevel 1 (
  echo لازم تشغّل الملف ده كمدير: كليك يمين ^> Run as administrator
  powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
  exit /b
)
set "MSI="
for %%f in ("%~dp0raqeeb-*.msi") do set "MSI=%%~ff"
if not defined MSI (
  echo مش لاقي ملف raqeeb-*.msi جنب الملف ده.
  pause
  exit /b 1
)
set /p CODE=اكتب كود التسجيل (XXXXX-XXXXX):
if "%CODE%"=="" (
  echo لازم كود.
  pause
  exit /b 1
)
msiexec /i "%MSI%" ENROLL_CODE=%CODE% /qb /norestart /l*v "%TEMP%\raqeeb-install.log"
if errorlevel 1 (
  echo التثبيت فشل. السجل: %TEMP%\raqeeb-install.log
) else (
  echo اتثبت. العلامة الحمرا هتظهر جنب الساعة خلال دقيقة.
)
pause
