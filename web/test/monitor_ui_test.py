"""Browser test of «متابعة الأجهزة» (the «رقيب» dashboard), using the in-memory API.

    cd web && npx vite build --mode mock --outDir dist-mock && python3 test/monitor_ui_test.py
"""
import datetime
import os, sys, threading, http.server, functools, pathlib, tempfile
from playwright.sync_api import sync_playwright

HERE = pathlib.Path(__file__).resolve().parent
handler = functools.partial(type("Q", (http.server.SimpleHTTPRequestHandler,), {"log_message": lambda *a: None}), directory=str(HERE.parent / "dist-mock"))
srv = http.server.ThreadingHTTPServer(("127.0.0.1", 4174), handler)
threading.Thread(target=srv.serve_forever, daemon=True).start()
URL = "http://127.0.0.1:4174/"
OUT = os.environ.get("SHOTS", tempfile.mkdtemp(prefix="monitor-shots-")); os.makedirs(OUT, exist_ok=True)
errors = []


def page_with(browser, storage=None, w=1440, h=900):
    p = browser.new_context(viewport={"width": w, "height": h}, locale="ar-EG").new_page()
    p.on("console", lambda m: m.type == "error" and "Failed to load resource" not in m.text and errors.append(m.text))
    p.on("pageerror", lambda e: errors.append(str(e)))
    p.route("**/fonts.googleapis.com/**", lambda r: r.abort()); p.route("**/fonts.gstatic.com/**", lambda r: r.abort())
    p.goto(URL)
    if storage:
        p.evaluate("s => { for (const [k,v] of Object.entries(s)) localStorage.setItem(k,v) }", storage)
        p.reload()
    return p


def check(cond, msg):
    if not cond:
        errors.append(msg)


with sync_playwright() as pw:
    b = pw.chromium.launch(executable_path=os.environ.get("CHROME") or None, args=["--no-sandbox"])
    p = page_with(b)
    p.wait_for_selector(".sidebar")
    check(p.locator(".nav-item", has_text="متابعة الأجهزة").count() == 1, "admin sees the monitor link")

    # الآن
    p.goto(URL + "#/monitor"); p.wait_for_selector(".mon-card")
    check(p.locator(".mon-card").count() == 6, "six employees live")
    p.click(".chip:has-text('حسب القسم')"); p.wait_for_selector(".mon-live-group")
    check(p.locator(".mon-live-group").count() == 2 and p.locator(".mon-card").count() == 6, "live by section")
    p.click(".chip:has-text('حسب القسم')"); p.wait_for_function("!document.querySelector('.mon-live-group')")
    p.screenshot(path=f"{OUT}/m01_live.png", full_page=True)
    check(p.locator(".mon-card:has-text('أحمد علي') .mon-kind-tag.k-unproductive").count() == 1, "the current window is unproductive")
    check("منتج 79%" in p.inner_text(".mon-card:has-text('أحمد علي')"), "today's productive share on the card")
    p.click(".stat:has-text('على حاجة غير منتجة')"); check(p.locator(".mon-card").count() == 1, "filter unproductive now")
    p.click(".stat:has-text('حركة مشبوهة')"); check(p.locator(".mon-card").count() == 1, "filter suspicious")
    p.wait_for_selector(".stat:has-text('في إجازة')")
    p.click(".stat:has-text('في إجازة')"); check(p.locator(".mon-card").count() == 1 and "إجازة سنوية لحد" in p.inner_text(".mon-card"), "on leave today, from HR")
    p.click(".stat:has-text('مش متصلين')"); check(p.locator(".mon-card:has-text('محمود فتحي')").count() == 0, "on leave is not offline"); p.click(".stat:has-text('حركة مشبوهة')")

    check("⚠ 1 تنبيه" in p.inner_text(".mon-card:has-text('سارة يوسف')"), "open alert on the live card")
    p.click(".stat:has-text('في استراحة')"); check(p.locator(".mon-card").count() == 1, "filter on a break")
    check("صلاة من" in p.inner_text(".mon-card:has-text('منى حسن')"), "the break on the live card")
    check(p.locator(".nav-item:has-text('متابعة الأجهزة') .nav-count").inner_text() == "3", "sidebar alert count")

    # التنبيهات
    p.goto(URL + "#/monitor/alerts"); p.wait_for_selector(".mon-alert")
    check(p.locator(".mon-alert").count() == 3, "three open alerts")
    p.screenshot(path=f"{OUT}/m10_alerts.png", full_page=True)
    card = p.locator(".mon-alert:has-text('ماوس بيتحرك')")
    card.locator("button:has-text('اتعامل معاه')").click()
    card.locator("input[aria-label='ملاحظة']").fill("كان بيتفرج على فيديو تدريب")
    card.locator("select[aria-label='إيقاف مؤقت']").select_option("7")
    card.locator("button:has-text('مش مشكلة')").click()
    p.wait_for_function("document.querySelectorAll('.mon-alert').length === 2")
    p.click(".chip:has-text('مش مشكلة')"); p.wait_for_selector(".mon-alert:has-text('فيديو تدريب')")
    p.select_option("select[aria-label='الأهمية']", "high"); p.click(".chip:has-text('مفتوحة')"); p.wait_for_timeout(200)
    check(p.locator(".mon-alert").count() == 1, "severity filter")
    p.click(".chip:has-text('مش مشكلة')"); p.select_option("select[aria-label='الأهمية']", ""); p.wait_for_selector(".mon-alert:has-text('فيديو تدريب')")
    with p.expect_download() as dl:
        p.click(".export-btns button:has-text('Excel')")
    import openpyxl
    xp = f"{OUT}/alerts.xlsx"; dl.value.save_as(xp)
    cells = [c for row in openpyxl.load_workbook(xp).active.iter_rows(values_only=True) for c in row if c is not None]
    check(dl.value.suggested_filename.startswith("monitor-alerts-dismissed") and "كان بيتفرج على فيديو تدريب" in cells and "مش مشكلة" in cells, "alerts export")
    p.click(".chip:has-text('مفتوحة')"); p.wait_for_selector("button:has-text('علّم الكل')"); p.wait_for_timeout(400)
    p.once("dialog", lambda d: d.accept()); p.click("button:has-text('علّم الكل')")
    p.wait_for_function("document.querySelectorAll('.mon-alert').length === 0")
    check(p.locator(".mon-alert").count() == 0, "all open alerts acknowledged at once")
    p.goto(URL + "#/monitor/alerts/rules"); p.wait_for_selector(".mon-rule")
    p.wait_for_selector(".mon-mutes tbody tr")
    check(p.locator(".mon-mutes tbody tr").count() == 1 and "فيديو تدريب" in p.inner_text(".mon-mutes"), "a paused alert kind for one employee")
    p.click(".mon-mutes button:has-text('رجّعه')"); p.wait_for_function("!document.querySelector('.mon-mutes')")
    check(p.locator(".mon-rule").count() == 14, "fourteen rules")
    check(p.locator(".mon-rule:has-text('مش بيتحدّث')").count() == 1, "the update rule")
    check(p.locator(".mon-rule:has-text('غير منتجة')").count() == 1, "the unproductive-time rule")
    check(p.locator(".mon-rule:has-text('بصم ومفيش شغل على الجهاز')").count() == 1 and p.locator(".mon-rule:has-text('آخر 30 يوم')").count() == 1, "the fingerprint rules, explained")
    rule = p.locator(".mon-rule:has-text('من برنامج')")
    rule.locator("input[type=number]").fill("3"); rule.locator("button:has-text('حفظ')").click()
    rule.locator(".alert-ok").wait_for()
    p.screenshot(path=f"{OUT}/m11_rules.png", full_page=True)

    # يوم موظف
    p.goto(URL + "#/monitor"); p.wait_for_selector(".mon-card")
    p.click(".mon-card:has-text('سارة يوسف')"); p.wait_for_selector(".mon-tl-m")
    p.wait_for_selector(".mon-day-alerts .mon-alert")
    check(p.locator(".mon-tl-m").count() > 300, "timeline minutes")
    box = p.locator(".mon-tl").bounding_box(); p.mouse.move(box["x"] + box["width"] * 0.3, box["y"] + 20); p.wait_for_timeout(100)
    check("EXCEL.EXE" in p.inner_text(".mon-tl-hover") or "chrome.exe" in p.inner_text(".mon-tl-hover"), "hover shows the minute")
    # الاستراحات و«كنت فين؟»
    check(p.locator(".mon-tl-m.mon-break").count() == 30 and p.locator(".mon-tl-m.mon-away").count() == 20, "break and away minutes on the timeline")
    check("استراحة" in p.inner_text(".mon-legend") and "شغل بعيد عن الجهاز" in p.inner_text(".mon-legend"), "timeline legend")
    check(p.locator(".mon-periods li").count() == 2, "two periods")
    p.locator(".mon-periods li:has-text('اجتماع') button:has-text('مش مقبول')").click()
    p.wait_for_selector(".mon-periods li.rejected:has-text('اجتماع')")
    check(p.locator(".mon-tl-m.mon-away").count() == 0, "a refused meeting goes back to idle")
    p.locator(".mon-periods li:has-text('اجتماع') button:has-text('مقبول')").click()
    p.wait_for_function("document.querySelectorAll('.mon-tl-m.mon-away').length === 20")
    check(p.locator("select[aria-label='موظف تاني'] option").count() == 6, "switch employee on the day page")
    p.fill("input[aria-label='ملاحظة جديدة']", "طلب يخرج بدري عشان مشوار"); p.click(".mon-note-form button:has-text('ضيف')")
    p.wait_for_selector(".mon-note:has-text('مشوار')")
    p.locator(".mon-note:has-text('مشوار') button:has-text('امسح')").click(); p.wait_for_function("!document.body.innerText.includes('عشان مشوار')")
    check(p.locator(".mon-note:has-text('مشوار')").count() == 0 and p.locator(".mon-note").count() == 1, "a note on the day, written and deleted")
    p.wait_for_selector(".mon-shot img")
    p.screenshot(path=f"{OUT}/m02_day.png", full_page=True)
    p.locator(".mon-shot").first.click(); p.wait_for_selector(".mon-viewer-body img")
    p.keyboard.press("ArrowLeft"); p.wait_for_timeout(150)
    check("2 /" in p.inner_text(".mon-viewer-nav"), "viewer next with the left arrow")
    p.screenshot(path=f"{OUT}/m03_viewer.png")
    p.keyboard.press("Escape"); check(p.locator(".mon-viewer").count() == 0, "viewer closes")

    # لقطات
    p.goto(URL + "#/monitor/shots"); p.wait_for_selector(".mon-shot img")
    p.click(".chip:has-text('حاجة غريبة')"); p.wait_for_timeout(150)
    check(p.locator(".mon-shot").count() == 1, "flagged screenshots")
    p.click(".chip:has-text('غير منتجة')"); p.wait_for_timeout(150)
    check(p.locator(".mon-shot").count() == 1 and "(1)" in p.inner_text(".chip:has-text('غير منتجة')"), "screenshots on unproductive sites")

    # الحضور
    p.goto(URL + "#/monitor/attendance"); p.wait_for_selector(".table tbody tr")
    check(p.locator(".table tbody tr").count() == 6, "one row per employee")
    p.wait_for_selector(".mon-daysoff")
    check("محمود فتحي" in p.inner_text(".mon-daysoff") and "إجازة سنوية" in p.inner_text(".mon-daysoff"), "HR leaves in attendance")
    p.click(".chip:has-text('جدول بالألوان')"); p.wait_for_selector(".mon-grid")
    p.screenshot(path=f"{OUT}/m19_daysoff.png", full_page=True)
    check(p.locator(".mon-grid tbody tr").count() == 6 and p.locator(".mon-grid-cell.g-ok").count() > 0, "attendance grid")
    p.screenshot(path=f"{OUT}/m18_grid.png", full_page=True)
    p.locator(".mon-grid-cell.g-ok").first.click(); p.wait_for_url("**/monitor/day/**")
    p.go_back(); p.wait_for_selector(".chip:has-text('ملخص لكل موظف')"); p.click(".chip:has-text('ملخص لكل موظف')"); p.wait_for_selector(".table tbody tr")
    check(p.locator("th:has-text('إضافي')").count() == 1, "overtime column")
    p.wait_for_function("[...document.querySelectorAll('tr')].some(t => t.innerText.includes('أحمد علي') && t.querySelector('.mon-ot').innerText.includes('س'))")
    check(p.locator("tr:has-text('منى حسن') .mon-ot").inner_text() == "—", "no overtime, a dash")
    p.screenshot(path=f"{OUT}/m04_attendance.png", full_page=True)
    p.click(".chip:has-text('يوم بيوم')"); p.wait_for_selector(".badge:has-text('غياب')")
    p.click(".chip:has-text('آخر 30 يوم')"); p.wait_for_function("location.hash.includes('from=')")
    p.wait_for_selector(".badge:has-text('إجازة رسمية: شم النسيم')")
    check(p.locator(".badge:has-text('إجازة رسمية: شم النسيم')").count() == 6, "a holiday is off for everyone, not absence")
    check(p.locator(".badge:has-text('إجازة سنوية')").count() >= 1, "a leave shows its kind")
    check(p.locator("th:has-text('البصمة')").count() == 1, "the fingerprint column")
    check(p.locator("td.mono:has-text('08:56 – 17:04')").count() >= 1, "punch in and out")
    with p.expect_download() as dl:
        p.click(".export-btns button:has-text('Excel')")
    check(dl.value.suggested_filename.startswith("monitor-attendance-days-"), "attendance day-by-day export")
    import openpyxl
    xp = f"{OUT}/attendance.xlsx"; dl.value.save_as(xp)
    ws = openpyxl.load_workbook(xp).active
    cells = [c for row in ws.iter_rows(values_only=True) for c in row if c is not None]
    check("بصمة الدخول" in cells and "08:56" in cells, "the punch is in the export")
    check("إضافي بعد المواعيد (دقيقة)" in cells and 45 in cells, "overtime in the export")
    check(p.locator("td.mono .badge-warn[title*='بعد البصمة']").count() >= 1, "PC an hour after the punch is flagged")

    # «جهازي»: my own days, what is collected, my breaks — and nothing about the others
    p.goto(URL + "#/my-pc"); p.wait_for_selector(".my-pc-days tbody tr")
    check(p.locator(".my-pc-days tbody tr").count() == 14, "two weeks by default")
    check(p.locator(".my-pc-collects li").count() >= 4, "what is collected, in words")
    check("suspicious" not in p.content() and "مشبوه" not in p.inner_text(".my-pc"), "no suspicious minutes on my page")
    p.click(".chip:has-text('آخر 7 يوم')"); p.wait_for_function("document.querySelectorAll('.my-pc-days tbody tr').length === 7")
    p.screenshot(path=f"{OUT}/m16_my_pc.png", full_page=True)

    # البرامج
    p.goto(URL + "#/monitor/apps"); p.wait_for_selector(".mon-apps .mon-kind-bar")
    check(p.locator(".mon-productivity tbody tr").count() == 2, "productive time per employee")
    check("79%" in p.inner_text(".mon-productivity"), "his productive share")
    check(p.locator(".mon-word-list li").count() == 3, "title words listed")
    p.fill(".mon-word-form input", "TikTok"); p.click(".mon-word-form button:has-text('أضف')")
    p.wait_for_function("document.querySelectorAll('.mon-word-list li').length === 4")
    check(p.locator(".mon-word-list li:has-text('tiktok')").count() == 1, "a new word, lower-case")
    p.select_option("select[aria-label='تصنيف WhatsApp.exe']", "unproductive")
    p.wait_for_selector("tr:has-text('WhatsApp.exe') .k-unproductive[style*='width']")
    p.screenshot(path=f"{OUT}/m05_apps.png", full_page=True)

    # الأجهزة
    p.goto(URL + "#/monitor/devices"); p.wait_for_selector(".table tbody tr")
    check("فشل 6 مرة" in p.inner_text("tr:has-text('PC-01')") and "403" in p.inner_text("tr:has-text('PC-01')"), "failed update and its reason")
    check("مستني تحديث 1.0.3" in p.inner_text("tr:has-text('PC-03')"), "an update waiting")
    p.click("button:has-text('اعمل كود')"); p.wait_for_selector(".mon-code")
    check("K7M2P-QX9RT" in p.inner_text(".mon-code"), "enroll code shown")
    p.click("tr.row-link:has-text('PC-03')"); p.wait_for_selector(".mon-device")
    check("فرق 7 دقيقة" in p.inner_text("main"), "clock skew flagged")
    p.click(".mon-commands button:has-text('لقطة شاشة دلوقتي')"); p.wait_for_selector(".alert-ok")
    p.screenshot(path=f"{OUT}/m06_devices.png", full_page=True)
    # استهلاك البرنامج والسجلات
    check(p.locator(".mon-cost .badge-warn").count() >= 1, "a heavy agent is flagged")
    p.click("tr.row-link:has-text('PC-01')"); p.wait_for_url("**/monitor/devices/d-1"); p.wait_for_selector("tr.row-open:has-text('PC-01')")
    p.wait_for_selector("h3:has-text('استهلاك البرنامج على الجهاز')"); p.wait_for_selector(".mon-logs")
    p.click(".mon-commands button:has-text('ابعت السجلات')"); p.wait_for_selector(".alert-ok")
    p.click(".mon-logs button:has-text('اعرض')"); p.wait_for_selector(".mon-log-view pre")
    check("collector started" in p.inner_text(".mon-log-view pre"), "log text shown")
    p.click(".mon-log-view .chip:has-text('collector-1.log')")
    check("collector 1.0.1 started" in p.inner_text(".mon-log-view pre"), "second log file")
    with p.expect_download() as dl:
        p.click(".mon-log-view button:has-text('تنزيل')")
    check(dl.value.suggested_filename == "raqeeb-logs-3.txt", "log download")
    p.screenshot(path=f"{OUT}/m15_device_health.png", full_page=True)

    # الموظفين = الفريق (0082): no separate employee form; follow someone from the team
    p.goto(URL + "#/monitor/people"); p.wait_for_selector(".mon-people")
    check(p.locator("button:has-text('+ موظف')").count() == 0 and p.locator("button:has-text('+ قسم')").count() == 0, "no separate employees / departments")
    check(p.locator(".mon-people td.strong:has-text('Osama')").count() == 0, "only the followed by default")
    p.click(".chip:has-text('الفريق كله')"); p.wait_for_selector(".mon-people td.strong:has-text('Osama')")
    p.click("tr:has-text('Osama') button:has-text('تعديل')"); p.check(".mon-form input[type=checkbox]")
    p.click(".mon-form button.btn-primary"); p.wait_for_selector("tr:has-text('Osama'):not(.dim)")
    check(p.locator("button:has-text('تعديل الأقسام')").count() == 1, "sections are edited in the team settings")
    p.screenshot(path=f"{OUT}/m07_people.png", full_page=True)

    # الإعدادات
    p.goto(URL + "#/monitor/policies"); p.wait_for_selector(".mon-policy")
    p.locator(".mon-policy input[type=number]").first.fill("240")
    p.click("button:has-text('حفظ')"); p.wait_for_selector(".alert-ok")
    check(p.locator("optgroup[label='قسم']").count() == 0, "no department level")
    p.click(".chip:has-text('محمود فتحي')"); p.wait_for_selector(".mon-inherited")
    check(p.locator(".mon-policy-on input:checked").count() == 1, "an employee overrides one setting")
    check(p.locator(".mon-hr-hours").count() == 1 and p.locator(".mon-policy td:has-text('بداية المواعيد')").count() == 0, "a person's hours come from HR")
    check(p.locator(".mon-policy:has-text('ابدأ استراحة')").count() == 1 and p.locator(".mon-policy:has-text('كنت فين؟')").count() == 1, "break settings")
    p.screenshot(path=f"{OUT}/m08_policies.png", full_page=True)

    # التقارير: الفريق ← موظف ← يوم
    p.goto(URL + "#/monitor/reports?from=2026-12-01&to=2026-12-16"); p.wait_for_selector(".mon-report-table tbody tr")
    check(p.locator(".mon-report-table tbody tr").count() >= 6, "employees in the team report")
    check(p.locator(".mon-report-table th:has-text('الإنجاز')").count() == 1, "the work done next to the PC time")
    p.click(".chip:has-text('الإنجاز')")
    check("/ساعة" in p.locator(".mon-report-table tbody tr").first.inner_text(), "output per work hour, best first")
    check(p.locator(".mon-chart:not(.mon-trend) .mon-chart-col").count() == 16, "one bar per day")
    off = p.locator(".mon-chart:not(.mon-trend) .mon-chart-col.off").count()
    check(off in (2, 3), f"Fridays (and the mock holiday when it falls in the range) faded: {off}")
    p.locator(".mon-chart:not(.mon-trend) .mon-chart-col").nth(3).hover()
    check("شغل" in p.inner_text(".mon-chart:not(.mon-trend) .mon-tl-hover"), "chart hover readout")
    p.wait_for_selector(".mon-trend .mon-chart-col")
    check(p.locator(".mon-trend .mon-chart-col").count() == 8, "the team's eight weeks")
    p.wait_for_selector(".mon-heat td")
    check(p.locator(".mon-heat tbody tr").count() == 6 and p.locator(".mon-heat tbody tr >> nth=0 >> td").count() >= 11, "hours heat map")
    p.locator(".mon-trend .mon-chart-col").nth(4).hover()
    check("6 موظف" in p.inner_text(".mon-trend .mon-tl-hover") and "للفرد" in p.inner_text(".mon-trend .mon-tl-hover"), "team week readout")
    check(p.locator(".mon-report-table th:has-text('إضافي')").count() == 1, "overtime column in the report")
    check(p.locator(".stat:has-text('إضافي · أيام إجازة')").count() == 1, "overtime in the report totals")
    check(p.locator(".mon-report-table th:has-text('منتج')").count() == 1, "productive share column")
    p.click(".chip:has-text('الوقت المنتج')")
    check("78%" in p.locator(".mon-report-table tbody tr").first.inner_text(), "most productive first")
    check(p.locator(".stat:has-text('وقت منتج')").count() == 1, "productive share in the totals")
    check(p.locator("td:has-text('المخزن')").count() >= 1, "groups table")
    check(p.locator("h2:has-text('الأقسام') + table th:has-text('منتج')").count() == 1 and "%" in p.locator("h2:has-text('الأقسام') + table tbody tr").first.inner_text(), "productive share per section")
    check(p.locator(".mon-chart .mon-break").count() > 0 and "استراحة · بعيد" in p.inner_text(".mon-report-table thead"), "break and away in the report")
    with p.expect_download() as dl:
        p.click("button:has-text('Excel')")
    check(dl.value.suggested_filename.endswith(".xlsx"), "excel export")
    p.screenshot(path=f"{OUT}/m12_report.png", full_page=True)
    p.emulate_media(media="print"); p.screenshot(path=f"{OUT}/m13_report_print.png", full_page=True)
    check(not p.locator(".sidebar").is_visible() and p.locator(".mon-print-head").is_visible(), "print layout")
    p.emulate_media(media="screen")
    p.locator(".chip", has_text="الأكتر شغل").click()
    p.locator(".mon-report-table tbody tr", has_text="سارة يوسف").click()
    p.wait_for_url("**/monitor/reports/4?**"); p.wait_for_selector(".mon-report-back")
    check(p.locator(".table-compact tbody tr").count() >= 16, "employee per-day rows")
    p.wait_for_selector(".mon-trend .mon-chart-col")
    check(p.locator(".mon-trend .mon-chart-col").count() == 8, "eight weeks")
    p.wait_for_selector(".mon-vs")
    p.wait_for_selector(".mon-note-cell .badge")
    check(p.locator(".mon-note-cell .badge").count() == 1 and p.locator("th:has-text('ملاحظات')").count() == 1, "notes in the employee report")
    check(p.locator(".mon-vs tbody tr").count() >= 4 and "من" in p.inner_text(".mon-vs tbody tr >> nth=0"), "against the team")
    check("الأسبوع اللي فات مقارنة" in p.inner_text(".mon-trend"), "last week against the one before")
    p.locator(".mon-trend .mon-chart-col").nth(5).hover()
    check("منتج" in p.inner_text(".mon-trend .mon-tl-hover") and "حضر" in p.inner_text(".mon-trend .mon-tl-hover"), "week hover readout")
    p.screenshot(path=f"{OUT}/m17_trend.png", full_page=True)
    p.screenshot(path=f"{OUT}/m14_report_employee.png", full_page=True)
    p.locator(".chip", has_text="الشهر اللي فات").click(); _lm_end = datetime.date.today().replace(day=1) - datetime.timedelta(days=1)
    p.wait_for_url(f"**from={_lm_end.replace(day=1)}&to={_lm_end}**"); p.wait_for_timeout(300)
    check(p.locator(".mon-chart:not(.mon-trend) .mon-chart-col").count() == _lm_end.day, "last month preset")
    p.locator("button:has-text('كل الموظفين')").click(); p.wait_for_selector(".mon-report-table")

    # التحديثات والسجل
    p.goto(URL + "#/monitor/releases"); p.wait_for_selector("td:has-text('1.0.1')")
    p.goto(URL + "#/monitor/audit"); p.wait_for_selector("td:has-text('فتح لقطة شاشة')")

    # a supervisor without screenshots: no screenshot tab, no management tabs
    p2 = page_with(b, {"mockRole": "editor", "mockPerms": '["monitor_view_group"]'})
    p2.goto(URL + "#/monitor"); p2.wait_for_selector(".mon-card")
    tabs = p2.inner_text(".page-tabs")
    check("لقطات" not in tabs and "الإعدادات" not in tabs and "التنبيهات" not in tabs and "الحضور" in tabs and "التقارير" in tabs, f"supervisor tabs: {tabs}")
    # an editor with no monitor permission: no link
    p3 = page_with(b, {"mockRole": "editor", "mockPerms": '["import"]'})
    p3.wait_for_selector(".sidebar")
    check(p3.locator(".nav-item", has_text="متابعة الأجهزة").count() == 0, "no link without permission")
    # narrow screen
    p4 = page_with(b, w=820, h=1000); p4.goto(URL + "#/monitor/day/4"); p4.wait_for_selector(".mon-tl-m")
    p4.wait_for_selector(".mon-kind-bar")
    p4.click("button:has-text('لوّن حسب التصنيف')"); p4.wait_for_selector(".mon-tl-m.mon-tl-kind")
    check(p4.locator(".mon-legend:has-text('شغل منتج')").count() == 1, "timeline colored by kind")
    check(p4.locator(".mon-tl-m.k-productive").count() > 0, "productive minutes in the timeline")
    check(p4.locator(".stat:has-text('وقت منتج')").count() == 1, "productive share of the day")
    p4.screenshot(path=f"{OUT}/m09_day_narrow.png", full_page=True)
    p4.goto(URL + "#/monitor/day/1?d=" + p4.evaluate("[7, 6].map((n) => new Date(Date.now() - n * 864e5).toLocaleDateString('en-CA', { timeZone: 'Africa/Cairo' })).find((d) => new Date(d).getUTCDay() !== 5)"))   # not a Friday: nobody works then in the test data
    p4.wait_for_selector(".mon-tl-m")
    p4.wait_for_selector(".stat:has-text('إضافي'), .stat:has-text('شغل في يوم إجازة')")
    b.close()

print("screenshots:", OUT)
if errors:
    print("FAILED:\n  " + "\n  ".join(errors)); sys.exit(1)
print("monitor UI OK")
