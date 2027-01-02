"""Browser test of every screen, using the in-memory API (no Supabase needed).

    cd web && npx vite build --mode mock --outDir dist-mock && python3 test/ui_test.py

Needs: pip install playwright openpyxl  (+ a Chrome/Chromium; set CHROME=/path/to/chrome if not /usr/bin/google-chrome)
"""
import time
import sys, threading, http.server, functools, os, pathlib, tempfile
import openpyxl
from playwright.sync_api import sync_playwright
HERE = pathlib.Path(__file__).resolve().parent
DIST = str(HERE.parent / "dist-mock")
class Quiet(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *a): pass
handler = functools.partial(Quiet, directory=DIST)
srv = http.server.ThreadingHTTPServer(("127.0.0.1", 4173), handler)
threading.Thread(target=srv.serve_forever, daemon=True).start()
URL = "http://127.0.0.1:4173/"
OUT = os.environ.get("SHOTS", tempfile.mkdtemp(prefix="ui-shots-")); os.makedirs(OUT, exist_ok=True)
XLSX = os.path.join(OUT, "noon_catalog_test.xlsx")
wb = openpyxl.Workbook(); ws = wb.active
for row in [["sku", "partner_sku", "title", "barcode", "price", "family", "url"],
            ["N90000001A", "PS-1", "عطر رجالي 100 مل", "6281111111111", 149, "Fragrance", "https://www.noon.com/saudi-en/x"],
            ["N90000002A", "PS-2", "عطر نسائي 50 مل", 6281111111112, 129.5, "Fragrance", ""],
            ["N90000003A", "PS-3", "مزيل عرق", "", 25, "Personal Care", ""],
            ["N90000004A", "PS-4", "منتج مكرر 1", "6281111111114", 10, "Home", ""],
            ["n90000004a", "PS-5", "منتج مكرر 2", "6281111111115", 10, "Home", ""],
            ["N90000006A", "PS-6", "باركود علمي", "6.28E+12", 10, "Home", ""],
            ["N40292817A", "BC-SH-400", "شامبو بالأرجان 400 مل (اسم جديد)", "6281000000011", 62, "Beauty", ""],
            # Noon FBN inventory style: same SKU on several rows (one per warehouse), one price cell is #N/A
            ["N90000007A", "PS-7", "كريم يد", "6281111111117", 35, "Beauty", ""],
            ["N90000007A", "PS-7", "كريم يد", "6281111111117", 35, "Beauty", ""],
            ["N90000007A", "PS-7", "كريم يد", "6281111111117", "#N/A", "Beauty", ""]]:
    ws.append(row)
ws["E11"].data_type = "s"   # "#N/A" as text, the way it comes in Noon's CSV export
wb.save(XLSX)
errors = []

def go_tab(pg, name, sub=None):
    pg.wait_for_selector(".ptabs button")
    pg.click(f".ptabs button:has-text('{name}')"); pg.wait_for_timeout(250)
    if sub: pg.click(f".seg-switch button:has-text('{sub}')"); pg.wait_for_timeout(250)

def pen(p, label):
    p.click(f"button[aria-label='تعديل {label}']")
    try: p.wait_for_selector("form.inline-edit", timeout=3000)
    except Exception:   # clicked while the page was refreshing after the last save: click again
        p.click(f"button[aria-label='تعديل {label}']"); p.wait_for_selector("form.inline-edit")


def save(p):
    p.click("form.inline-edit button.btn-primary")


def wait_text(p, sel, text, timeout=5000):
    p.wait_for_function("([s, t]) => document.querySelector(s) && document.querySelector(s).innerText.includes(t)", arg=[sel, text], timeout=timeout)
def wait_loc(p, sel, text, timeout=5000):
    p.locator(sel, has_text=text).first.wait_for(timeout=timeout)


def page_with(browser, storage=None, w=1440, h=900):
    ctx = browser.new_context(viewport={"width": w, "height": h}, locale="ar-EG", accept_downloads=True)
    p = ctx.new_page()
    p.on("console", lambda m: m.type == "error" and errors.append(m.text))
    p.on("pageerror", lambda e: errors.append(str(e)))
    p.route("**/fonts.googleapis.com/**", lambda r: r.abort()); p.route("**/fonts.gstatic.com/**", lambda r: r.abort())
    p.goto(URL)
    if storage:
        p.evaluate("s => { for (const [k,v] of Object.entries(s)) localStorage.setItem(k,v) }", storage)
        p.reload()
    return p
with sync_playwright() as pw:
    b = pw.chromium.launch(executable_path=os.environ.get("CHROME", "/usr/bin/google-chrome"), args=["--no-sandbox"])
    p = page_with(b)
    p.wait_for_selector("text=لوحة المتابعة"); p.wait_for_selector(".stat-value")
    p.wait_for_selector(".ov-hero .ov-big"); p.wait_for_selector(".ov-chart svg .bar-last")
    assert "30,210" in p.inner_text(".ov-big") and p.locator(".ov-chart svg g").count() == 30
    p.wait_for_function("document.querySelectorAll('.ov-rows .ov-row').length + document.querySelectorAll('.ov-clear .btn-link').length === 9")
    assert p.locator(".ov-col.c-bad .ov-row").count() >= 2 and p.locator(".ov-strip .ov-fact").count() == 5, "urgent column + the facts strip"
    wait_text(p, ".overview", "مهام متأخرة"); wait_text(p, ".ov-movers", "أكبر نمو"); wait_text(p, ".ov-decisions", "تكلفة مثبتة")
    p.hover(".ov-chart svg g:nth-of-type(10)"); wait_text(p, ".ov-chart-foot", "قطعة")
    p.mouse.move(0, 0)
    # «آخر التحديثات»: the 24-hour timeline opens on the newest failure; a mark shows its detail; 3 days widens it
    p.wait_for_selector(".tl .tl-mark"); wait_text(p, ".tl-detail", "ماجهزش")
    assert p.locator(".tl-lane").count() == 6 and p.locator(".tl-team .tl-bar").count() >= 5, "5 lanes + the team"
    p.click(".tl-mark.t-run"); wait_text(p, ".tl-detail", "شغال دلوقتي")
    p.hover(".tl-mark.t-warn"); p.wait_for_selector(".tl-mark.t-warn .tl-tip", state="visible")
    p.locator(".tl").screenshot(path=f"{OUT}/01d_timeline.png")
    p.click(".seg-toggle button:has-text('3 أيام')"); p.wait_for_selector(".seg-toggle button[aria-pressed=true]:has-text('3 أيام')")
    p.wait_for_function("document.querySelectorAll('.tl-axis .tl-day').length >= 2")
    p.locator(".tl").screenshot(path=f"{OUT}/01e_timeline_3d.png")
    p.click(".seg-toggle button:has-text('24 ساعة')"); p.mouse.move(0, 0)
    p.screenshot(path=f"{OUT}/01_dashboard.png", full_page=True)
    p.set_viewport_size({"width": 820, "height": 1000}); p.screenshot(path=f"{OUT}/01c_dashboard_narrow.png", full_page=True); p.set_viewport_size({"width": 1440, "height": 900})
    p.click(".ov-row:has-text('التكلفة زادت')"); p.wait_for_selector(".page-tabs button[aria-selected=true]:has-text('زيادة التكلفة')")
    p.goto(URL + "#/")
    # notifications bell: what the database keeps for me — unread count, opens the thing, closed ones faded
    p.wait_for_selector(".bell-btn .bell-n")
    n_unread = int(p.inner_text(".bell-btn .bell-n").replace("+", ""))
    assert n_unread >= 3, n_unread
    p.click(".bell-btn"); p.wait_for_selector(".bell-panel li")
    panel = p.inner_text(".bell-panel")
    assert "بعتلك مهمة" in panel and "للمراجعة" in panel and "بيخسر" in panel and "اتحلت" in panel, panel
    assert p.locator(".bell-item.closed").count() >= 1 and p.locator(".bell-item.t-bad").count() >= 1
    p.screenshot(path=f"{OUT}/01b_bell.png")
    p.click(".bell-item:has-text('بعتلك مهمة') >> nth=0"); p.wait_for_selector(".task-card .task-body")
    assert "/team/tasks" in p.url and "open=" in p.url
    p.wait_for_function(f"Number((document.querySelector('.bell-btn .bell-n')?.innerText || '0').replace('+', '')) === {n_unread - 1}")
    p.click(".bell-btn"); p.click(".bell-panel button:has-text('علّم الكل مقروء')")
    p.wait_for_selector(".bell-btn .bell-n", state="detached")
    p.click(".bell-panel button:has-text('إعدادات الإشعارات')")
    p.wait_for_selector(".notify-table")
    assert p.locator(".notify-group").count() == 3 and p.locator(".notify-table tbody tr").count() == 20
    p.select_option(".notify-table tr:has-text('بنود جديدة اتبعتتلك') select", "instant"); wait_text(p, ".alert-ok", "فوري")
    assert p.locator(".notify-table tr:has-text('مزامنة نون أو Odoo') input[aria-label^='تشغيل']").is_disabled(), "locked can't be off"
    row = p.locator(".notify-table tr:has-text('منتج بيبيع وبقى بيخسر')")
    row.locator(".param-form input").fill("20")
    row.locator(".param-form button:has-text('احفظ')").click(); wait_text(p, ".alert-ok", "اتحفظت")
    p.locator(".notify-table tr:has-text('موظف قال') input[aria-label^='يوصلني']").click(); wait_text(p, ".alert-ok", "اتكتم عندك")
    p.screenshot(path=f"{OUT}/53_notify_settings.png", full_page=True)
    # Settings → «صحة النظام»: every job, the next run, run now; sync from Odoo: request → running → finished
    # «فحص المنتجات»: paste codes (SKU, partner SKU, barcode, one unknown) → worst first, filters, not found, export
    p.goto(URL + "#/check"); p.wait_for_selector(".pc-decs .pc-dec")   # opens on the whole catalog
    p.screenshot(path=f"{OUT}/54_products_check_all.png", full_page=True)
    pf = page_with(b, {}); pf.goto(URL + "#/catalog"); pf.wait_for_selector("table tbody tr input[type=checkbox]")
    pf.locator("table tbody tr input[type=checkbox]").nth(0).check()
    pf.click(".cat-bulk button:has-text('ابعت للفريق')"); pf.wait_for_selector("[role=dialog]")
    bb = pf.locator("[role=dialog]").bounding_box(); assert bb["y"] < 900, f"send window off screen: {bb}"
    pf.close()
    # down the list, open a product, come back: same place on the page
    p.evaluate("window.scrollTo(0, 1500)"); p.wait_for_timeout(300)
    p.locator(".pc-table tbody tr .pc-prod button").nth(15).click(); p.wait_for_function("location.hash.includes('product')"); p.wait_for_timeout(600)
    p.go_back(); p.wait_for_selector(".pc-table tbody tr"); p.wait_for_timeout(800)
    assert abs(p.evaluate("window.scrollY") - 1500) < 10, p.evaluate("window.scrollY")
    p.evaluate("window.scrollTo(0, 0)")
    p.click(".pc-dec.d-raise"); p.wait_for_function("[...document.querySelectorAll('.pc-table tbody tr')].every((r) => r.innerText.includes('ارفع السعر'))")
    p.click(".pc-dec.d-raise")
    p.click(".pc-box summary"); p.wait_for_selector(".pc-input textarea")
    p.fill(".pc-input textarea", "N40292817A\nbc-sh-400x2, 6290000000777 N81000X\nNOPE-123")
    wait_text(p, ".pc-go .btn-primary", "افحص 5 كود"); p.click(".pc-go .btn-primary")
    wait_text(p, ".pc-box summary", "الأكواد اللي اتفحصت"); p.wait_for_selector(".pc-table tbody tr")
    assert p.locator(".pc-table tbody tr").count() == 4, "4 products found"
    assert "l-bad" in (p.locator(".pc-table tbody tr").first.get_attribute("class") or ""), "worst first"
    wait_text(p, ".pc-missing summary", "1 كود"); p.click(".pc-missing summary"); wait_text(p, ".pc-codes", "NOPE-123")
    wait_text(p, ".pc-table", "Partner BC-SH-400X2")
    p.screenshot(path=f"{OUT}/55_products_check.png", full_page=True)
    assert p.inner_text(".pc-lvl.l-ok b") == "2" and p.inner_text(".pc-lvl.l-bad b") == "1" and p.inner_text(".pc-lvl.l-warn b") == "1", "levels add up"
    # inside a product: the verdict, then the reason, then the suggested price
    bad = p.locator(".pc-table tbody tr.l-bad .pc-checks li")
    assert "بطيء جدًا" in bad.nth(0).inner_text() and "السبب" in bad.nth(1).inner_text() and "المقترح" in bad.nth(2).text_content(), "verdict → why → action (the rest folded)"
    wait_text(p, ".pc-table", "3 من ساعة ما وصل"); wait_text(p, ".pc-bar", "رصيد نون اليومي متسجل من 2026-11-29")
    wait_text(p, ".pc-table", "2 قطعة في الـ SKU (من الاسم)")
    # another period for the sales column
    p.select_option("#sales-period", "90"); wait_text(p, ".pc-table thead", "مبيعات 90 يوم")
    p.wait_for_function("!document.querySelector('.pc-table thead').innerText.includes('…')")
    p.select_option("#sales-period", "30")
    p.click(".pc-lvl.l-ok"); p.wait_for_function("document.querySelectorAll('.pc-table tbody tr').length === 2")
    p.click(".pc-lvl.l-ok"); p.wait_for_function("document.querySelectorAll('.pc-table tbody tr').length === 4")
    with p.expect_download() as dl:
        p.click("button:has-text('نزّل النتيجة Excel')")
    assert dl.value.suggested_filename.startswith("products-check-")
    p.click(".pc-table thead input[type=checkbox]"); wait_text(p, ".pc-bar", "اخترت 4")
    p.click("button:has-text('ابعت المحدد للفريق')"); p.wait_for_selector(".modal, [role=dialog]")
    p.keyboard.press("Escape")
    # open a product from the list and come back: same codes, result, filter and ticks (not the whole catalog again)
    p.click(".pc-lvl.l-ok"); p.wait_for_function("document.querySelectorAll('.pc-table tbody tr').length === 2")
    p.click(".pc-table tbody tr .pc-prod button"); p.wait_for_function("location.hash.includes('product')"); p.wait_for_timeout(500)
    p.go_back(); p.wait_for_selector(".pc-table tbody tr"); p.wait_for_timeout(300)
    assert p.locator(".pc-table tbody tr").count() == 2, "same filter after back"
    wait_text(p, ".pc-bar", "اخترت")
    wait_text(p, ".pc-box summary", "الأكواد اللي اتفحصت")
    p.click(".pc-lvl.l-ok"); p.wait_for_function("document.querySelectorAll('.pc-table tbody tr').length === 4")
    # a sheet: the codes column is found by its header
    open("/tmp/check.csv", "w").write("الاسم,Barcode,qty\nشامبو,6281000000011,3\nمكواة,6290000000888,1\n")
    p.goto(URL + "#/"); p.goto(URL + "#/check"); p.wait_for_selector(".pc-decs"); p.evaluate("document.querySelector('.pc-box').open = true")
    if p.locator(".pc-sheet").count(): p.click(".pc-sheet button:has-text('شيل الملف')")
    p.fill(".pc-input textarea", ""); p.wait_for_selector(".pc-drop")
    p.set_input_files(".pc-file input[type=file]", "/tmp/check.csv")
    p.wait_for_selector(".pc-sheet select"); assert p.input_value(".pc-sheet select") == "1", "Barcode column picked"
    wait_text(p, ".pc-go .btn-primary", "افحص 2 كود"); p.click(".pc-go .btn-primary")
    p.wait_for_function("document.querySelectorAll('.pc-table tbody tr').length === 3")   # shared barcode → 2 products + 1
    # pieces from the name: review the unclear ones (typed number), see the ones set from the name, pinned on the product page
    p.goto(URL + "#/review?qty"); p.wait_for_selector(".pq-table")
    wait_text(p, ".pack-qty .chips", "محتاج قرارك 2"); wait_text(p, ".pq-table", "الرقم ممكن يكون اللي جوه العبوة")
    p.screenshot(path=f"{OUT}/56_pack_qty.png", full_page=True)
    p.click(".pq-table tbody tr:first-child .pq-actions .btn:has-text('سيبه')")
    wait_text(p, ".alert", "اتثبت 1 منتج"); wait_text(p, ".pack-qty .chips", "محتاج قرارك 1")
    p.fill(".pq-table tbody tr:first-child .pq-input", "3")
    p.click(".pq-table tbody tr:first-child .pq-actions .btn:has-text('اعتمد')")
    wait_text(p, ".alert", "اتحدث عدد القطع لـ 1 منتج"); wait_text(p, ".pack-qty .chips", "محتاج قرارك 0")
    p.click(".pack-qty .chips .chip:has-text('اتحدث لوحده')"); wait_text(p, ".pq-table", "pack of 2")
    p.goto(URL + "#/product/N60000002A"); wait_text(p, "main", "📌 مثبت")
    p.click("button:has-text('ألغِ التثبيت')"); wait_text(p, "main", "اتلغى التثبيت")
    p.goto(URL + "#/product/N40292817B"); wait_text(p, "main", "من الاسم")
    # catalog: quick chips + the mark + the sales period
    p.goto(URL + "#/catalog"); p.wait_for_selector(".table tbody tr")
    p.click(".chips .chip:has-text('عدد القطع من الاسم')"); p.wait_for_function("document.querySelectorAll('.table tbody tr').length === 1")
    wait_text(p, ".table", "2 قطع من الاسم")
    p.click(".chips .chip:has-text('كل المنتجات')"); p.wait_for_function("document.querySelectorAll('.table tbody tr').length > 5")
    p.select_option("#sales-period", "60"); wait_text(p, ".table thead", "مبيعات 60 يوم"); wait_text(p, ".period-bar", "من ")
    p.select_option("#sales-period", "30"); wait_text(p, ".table thead", "مبيعات 30 يوم")
    # settings: the check's rules (admin edits, checks the numbers)
    p.goto(URL + "#/settings/pricing"); p.wait_for_selector(".check-rules input")
    p.locator(".check-rules .cr-row:has-text('كويس لو') input").fill("70")
    p.click(".check-rules .btn-primary"); wait_text(p, ".check-rules .alert", "لازم يكون أقل")
    p.locator(".check-rules .cr-row:has-text('كويس لو') input").fill("25")
    p.click(".check-rules .btn-primary"); wait_text(p, ".check-rules .alert", "اتحفظت القواعد")
    p.locator(".check-rules").screenshot(path=f"{OUT}/57_check_rules.png")
    p.goto(URL + "#/settings/health"); p.wait_for_selector(".sh-row")
    assert p.locator(".sh-row").count() == 5, "Noon full, Noon sales, Odoo, backup, e-mails"
    p.wait_for_selector(".sh-row:has-text('مبيعات نون'):has-text('8 ديسمبر')"); assert p.locator(".sh-row.t-warn:has-text('الإشعارات على الإيميل')").count() == 1
    p.click(".sh-row:has-text('الإشعارات') button:has-text('إزاي أظبطه')"); wait_text(p, ".sh-setup", "SMTP_HOST")
    p.click(".sh-row:has-text('مبيعات نون') button:has-text('شغّل')"); wait_text(p, ".alert-ok", "بدأت قراية مبيعات نون")
    p.screenshot(path=f"{OUT}/54_system_health.png", full_page=True)
    p.click("button:has-text('مزامنة الآن')"); p.wait_for_selector("text=بدأت المزامنة")
    p.wait_for_selector(".sh-row:has-text('التكلفة من Odoo') >> text=شغالة دلوقتي", timeout=15000)
    assert p.locator("button:has-text('جاري المزامنة')").is_disabled()
    p.wait_for_selector("text=7 تكلفة جديدة", timeout=30000)
    assert p.locator("button:has-text('مزامنة الآن')").is_enabled()
    # «متابعة الحساب» (0142): the month's 15 figures, day by day, and every account side by side
    p.click("nav a:has-text('متابعة الحساب'), .sidebar a:has-text('متابعة الحساب')"); p.wait_for_selector(".akpi .stat")
    assert p.locator(".akpi .stat").count() == 15, p.locator(".akpi .stat").count()
    wait_text(p, ".akpi", "مش متاح"); wait_text(p, ".akpi", "يوم بيوم"); p.wait_for_selector(".akpi-days tbody tr")
    p.screenshot(path=f"{OUT}/55_account_kpis.png", full_page=True)
    p.fill(".akpi-month input", "2026-11"); p.wait_for_function("document.querySelectorAll('.akpi-days tbody tr').length === 30")
    p.click(".akpi-controls button:has-text('كل الحسابات')"); p.wait_for_selector(".allac tbody tr")
    wait_text(p, ".allac", "الإجمالي"); wait_text(p, ".allac", "المخزون ÷ المبيعات")
    p.screenshot(path=f"{OUT}/56_accounts_kpis.png", full_page=True)
    # «مطابقة نون» (0143): stock and money at Noon, matched
    p.click("nav a:has-text('مطابقة نون'), .sidebar a:has-text('مطابقة نون')"); p.wait_for_selector(".recon-items tbody tr")
    assert p.locator(".recon .stat").count() == 4 and p.locator(".recon-items tbody tr").count() == 50
    wait_text(p, ".recon", "المفروض يكون عندهم"); wait_text(p, ".recon", "من أكتر من 14 يوم")
    p.screenshot(path=f"{OUT}/57_noon_recon.png", full_page=True)
    p.click(".recon button:has-text('عرض المزيد')"); p.wait_for_function("document.querySelectorAll('.recon-items tbody tr').length === 60")
    p.fill(".recon-tools input", "SHOPSTORE00003"); p.wait_for_function("document.querySelectorAll('.recon-items tbody tr').length === 1")
    p.click(".akpi-controls button:has-text('الفلوس')"); p.wait_for_selector(".recon-statements tbody tr")
    wait_text(p, ".recon", "كشوفات 2026-12-30 لـ 2026-12-31"); wait_text(p, ".recon", "لسه ما اتحوّلش")
    p.screenshot(path=f"{OUT}/58_noon_recon_money.png", full_page=True)
    p.goto(URL + "#/")
    # catalog + search + filter + paging
    p.click("text=الكتالوج"); p.wait_for_selector("table.table-click tbody tr")
    assert "72 منتج" in p.inner_text(".page-head"), p.inner_text(".page-head")
    p.screenshot(path=f"{OUT}/02_catalog.png", full_page=False)
    p.fill("input.search", "6281000000011"); p.wait_for_timeout(600)
    assert p.locator("table.table-click tbody tr").count() == 2, "barcode search should find 2 SKUs"
    p.fill("input.search", ""); p.wait_for_timeout(500)
    p.click("text=تحتاج مراجعة >> nth=0"); p.wait_for_timeout(300)
    n_review = p.locator("table.table-click tbody tr").count(); assert n_review == 5, n_review
    p.click(".chip >> text=كل المنتجات"); p.wait_for_timeout(300)
    assert p.locator(".cat-pager").count() == 2, "page controls above and below"
    p.click(".cat-pager-top button[aria-label='التالي']"); p.wait_for_timeout(300)
    assert p.input_value(".cat-pager-top input[aria-label='رقم الصفحة']") == "2" and "/ 2" in p.inner_text(".cat-pager-top")
    p.fill(".cat-pager-top input[aria-label='رقم الصفحة']", "1"); p.press(".cat-pager-top input[aria-label='رقم الصفحة']", "Enter"); p.wait_for_timeout(300)
    assert p.input_value(".cat-pager-bottom input[aria-label='رقم الصفحة']") == "1"
    p.select_option(".cat-pager-top select", "25"); p.wait_for_timeout(300)
    assert p.locator("table.table-click tbody tr").count() == 25 and "/ 3" in p.inner_text(".cat-pager-top")
    p.fill(".cat-pager-top input[aria-label='رقم الصفحة']", "3"); p.press(".cat-pager-top input[aria-label='رقم الصفحة']", "Enter"); p.wait_for_timeout(300)
    # open a product and come back: same filter, page and spot
    p.click(".chip >> text=تحتاج مراجعة"); p.wait_for_timeout(300)
    p.click(".chip >> text=كل المنتجات"); p.wait_for_timeout(300)
    p.fill(".cat-pager-top input[aria-label='رقم الصفحة']", "2"); p.press(".cat-pager-top input[aria-label='رقم الصفحة']", "Enter"); p.wait_for_timeout(400)
    p.evaluate("window.scrollTo(0, 900)"); p.wait_for_timeout(400)
    row = p.locator("table.table-click tbody tr").nth(12); row_sku = row.inner_text().split("\n")[0]
    row.focus(); p.keyboard.press("Enter"); p.wait_for_function("location.hash.includes('product')"); p.wait_for_timeout(600)
    p.go_back(); p.wait_for_selector("table.table-click tbody tr"); p.wait_for_timeout(500)
    assert p.input_value(".cat-pager-top input[aria-label='رقم الصفحة']") == "2", "same page after back"
    assert p.input_value(".cat-pager-top select") == "25", "same page size"
    assert p.evaluate("window.scrollY") > 600, p.evaluate("window.scrollY")
    p.select_option(".cat-pager-top select", "50"); p.wait_for_timeout(300)
    p.click(".cat-pager-top button[aria-label='التالي']"); p.wait_for_timeout(300)
    assert "/ 2" in p.inner_text(".cat-pager-top")
    p.screenshot(path=f"{OUT}/02b_catalog_pager.png", full_page=False)
    p.evaluate("sessionStorage.clear()")
    # product details + edits
    p.goto(URL + "#/product/N40292817B"); p.wait_for_selector(".cost-final")
    p.screenshot(path=f"{OUT}/03_product.png", full_page=True)
    # no edit boxes until a pencil is pressed
    assert p.locator("form.inline-edit").count() == 0 and p.locator("text=تعديل يدوي").count() == 0
    assert p.locator(".edit-pen").count() >= 8
    pen(p, "الخصم"); assert p.locator("form.inline-edit").count() == 1
    wait_text(p, "form.inline-edit .sib-note", "N40292817A")   # the same barcode gets the discount too
    p.screenshot(path=f"{OUT}/03a_pencil_discount.png", full_page=False)
    p.fill("form.inline-edit input[type=number]", "10"); save(p)
    p.wait_for_selector("text=تم حفظ الخصم"); wait_text(p, ".cost-final", "33.30")
    wait_text(p, "main", "واتطبق على 1 منتج تاني بنفس الباركود")
    assert p.locator("form.inline-edit").count() == 0, "form closes after save"
    pen(p, "عدد القطع"); p.fill("form.inline-edit input", "3"); save(p)
    p.wait_for_selector("text=تم حفظ عدد القطع"); wait_text(p, ".cost-final", "49.95")
    # cancel closes without saving
    pen(p, "عدد القطع"); p.fill("form.inline-edit input", "9"); p.click("form.inline-edit button:has-text('إلغاء')")
    assert p.locator("form.inline-edit").count() == 0; wait_text(p, ".cost-final", "49.95")
    # fixed discount larger than cost → error from rules, form stays open
    pen(p, "الخصم"); p.select_option("form.inline-edit select", "fixed"); p.fill("form.inline-edit input[type=number]", "500")
    wait_text(p, "form.inline-edit", "مش هيتحفظ"); save(p)
    p.wait_for_selector("form.inline-edit .alert-bad"); assert "أكبر من إجمالي التكلفة" in p.inner_text("form.inline-edit .alert-bad")
    p.click("form.inline-edit button:has-text('إلغاء')")
    pen(p, "سعر Noon الحالي"); p.fill("form.inline-edit input", "105"); save(p); p.wait_for_selector("text=تم تحديث سعر Noon")
    wait_text(p, "main", "105.00 ر.س")
    go_tab(p, "السجل")
    p.wait_for_function("[...document.querySelectorAll('section.card')].find((c) => c.querySelector('h2')?.innerText === 'سجل تغييرات التكلفة').querySelectorAll('tbody tr').length === 4")
    p.screenshot(path=f"{OUT}/04_product_after_edits.png", full_page=True)
    # edit product details (logged; SKU not editable)
    p.goto(URL + "#/product/N50011999A"); wait_text(p, ".prod-head", "N50011999A"); p.wait_for_selector(".edit-pen")
    assert p.locator("button[aria-label='تعديل SKU']").count() == 0, "SKU has no pencil"
    pen(p, "اسم المنتج"); p.fill("form.inline-edit input", "غسول وجه 150 مل"); save(p); p.wait_for_selector("text=تم حفظ اسم المنتج")
    wait_text(p, ".prod-head", "غسول وجه 150 مل")
    pen(p, "الباركود"); p.fill("form.inline-edit input", "6281234567890"); wait_text(p, "form.inline-edit", "هيتعلّم للمراجعة")
    save(p); p.wait_for_selector("text=تم حفظ الباركود"); wait_text(p, ".prod-head", "لم يُفحص بعد")
    assert p.locator("#product-history").count() == 0, "no site-made product history (it will come from Noon)"
    pen(p, "رابط Noon"); p.fill("form.inline-edit input", "noon.com/x")
    p.evaluate("document.querySelector('form.inline-edit input').type='text'")
    save(p); p.wait_for_selector("form.inline-edit .alert-bad"); assert "http" in p.inner_text("form.inline-edit .alert-bad")
    p.click("form.inline-edit button:has-text('إلغاء')")
    # single-product sync: the barcode was just typed in → sync this product only
    assert p.locator(".ph-actions button:has-text('مزامنة Odoo')").is_enabled()
    p.click(".ph-actions button:has-text('مزامنة Odoo')")
    p.wait_for_selector("text=جاري الجلب من Odoo", timeout=15000)
    assert p.locator(".ph-actions button:has-text('Odoo…')").is_disabled()
    p.wait_for_selector("text=اتجابت تكلفة جديدة من Odoo", timeout=30000)
    wait_text(p, ".prod-head", "تكلفة معتمدة"); wait_text(p, ".cost-final", "20.00"); wait_text(p, "main", "P05000")
    p.screenshot(path=f"{OUT}/04a_product_sync.png", full_page=False)
    # dashboard: single-product run shows as such and does not count as a catalog sync
    p.goto(URL + "#/settings/health"); p.wait_for_selector(".sh-row")
    assert p.locator("button:has-text('مزامنة الآن')").is_enabled()
    # manual cost: locked, logged, then unlock
    p.goto(URL + "#/product/N60000001A"); wait_text(p, ".prod-head", "N60000001A"); p.wait_for_selector(".edit-pen")
    pen(p, "تكلفة يدوية"); assert p.locator("form.inline-edit input").count() == 2, "cost + note boxes"
    p.fill("label:has-text('تكلفة الوحدة') input", "42.5"); p.fill("label:has-text('ملاحظة') input", "سعر المورد")
    wait_text(p, "form.inline-edit", "42.50")
    p.screenshot(path=f"{OUT}/04c_pencil_manual_cost.png", full_page=False)
    save(p); p.wait_for_selector("text=تم حفظ التكلفة اليدوية")
    wait_text(p, ".prod-head", "تكلفة يدوية مثبتة"); wait_text(p, ".cost-final", "42.50")
    go_tab(p, "السجل")
    assert p.locator("td:has-text('تكلفة يدوية (مثبتة)')").count() == 1 and p.locator("td:has-text('سعر المورد')").count() == 1
    p.screenshot(path=f"{OUT}/04b_manual_cost.png", full_page=True)
    go_tab(p, "نظرة عامة")
    assert p.locator(".ph-actions button:has-text('مزامنة Odoo')").is_disabled(), "locked manual cost → no product sync"
    pen(p, "تكلفة يدوية"); p.click("button:has-text('إلغاء التثبيت')"); p.wait_for_selector("text=تم إلغاء التثبيت")
    wait_text(p, ".prod-head", "لم يُفحص بعد"); wait_text(p, ".cost-final", "42.50")
    # fixed discount bigger than the manual cost is refused
    p.goto(URL + "#/product/N60000002A"); wait_text(p, ".prod-head", "N60000002A"); p.wait_for_selector(".edit-pen")
    pen(p, "تكلفة يدوية"); p.fill("label:has-text('تكلفة الوحدة') input", "0.5"); wait_text(p, "main", "عدّل الخصم الأول")
    save(p); p.wait_for_selector("form.inline-edit .alert-bad")
    assert "الخصم الثابت" in p.inner_text("form.inline-edit .alert-bad") and "تكلفة يدوية مثبتة" not in p.inner_text(".prod-head")
    # discount_exceeds_cost product resolved by editing
    p.goto(URL + "#/product/N60000002A"); p.wait_for_selector("text=الخصم الثابت (5)")
    pen(p, "الخصم"); p.fill("form.inline-edit input[type=number]", "1"); save(p); p.wait_for_selector("text=تم حفظ الخصم")
    wait_text(p, ".prod-head", "تكلفة معتمدة")
    # review page with candidates
    p.goto(URL + "#/review"); p.wait_for_selector("text=مراجعة التكلفة"); p.wait_for_selector("table tbody tr")
    p.locator("tr.rv-row").first.click(); p.wait_for_selector(".details-row")
    p.screenshot(path=f"{OUT}/05_review.png", full_page=True)
    # import
    p.goto(URL + "#/import"); p.set_input_files("input[type=file]", XLSX)
    p.wait_for_selector("text=ربط الأعمدة")
    sel = {k: p.locator(f".mapping label:has-text('{k}') select").input_value() for k in ["SKU (Noon)", "Partner SKU", "اسم المنتج", "سعر Noon", "التصنيف", "رابط المنتج"]}
    assert sel == {"SKU (Noon)": "sku", "Partner SKU": "partner_sku", "اسم المنتج": "title", "سعر Noon": "price", "التصنيف": "family", "رابط المنتج": "url"}, sel
    assert p.locator(".mapping label:has-text('الباركود') select").input_value() == "barcode", "barcode taken from the uploaded file"
    assert "المزامنة مع Noon نفسها مش بتجيب باركود" in p.inner_text("main")
    txt = p.inner_text(".checks"); assert "SKU متكرر" in txt and "هيتدمجوا" in txt and "#N/A" in txt, txt
    p.screenshot(path=f"{OUT}/06_import_preview.png", full_page=True)
    p.click("button:has-text('استيراد 10 صف')"); p.wait_for_selector("text=تقرير الاستيراد")
    p.wait_for_selector("text=الصفوف اللي ماتستوردتش")
    rep = p.inner_text("section:has-text('تقرير الاستيراد')")
    assert "ببيانات مختلفة" in rep, rep
    assert "اتدمج" in rep and "من غير سعر" in rep, rep
    p.screenshot(path=f"{OUT}/07_import_report.png", full_page=True)
    m = p.evaluate("window.__mock.mapping()"); assert m["sku"] == "sku", m
    # a new product from the uploaded file: barcode stored
    p.goto(URL + "#/product/N90000001A"); wait_text(p, ".prod-head", "N90000001A")
    assert "6281111111111" in p.inner_text("main"), "barcode from the uploaded file stored"
    # catalog: combined filters + export of exactly what is shown
    p.goto(URL + "#/catalog"); p.wait_for_selector("table tbody tr")
    p.click("button:has-text('بها مشكلات')"); p.wait_for_selector(".filter-summary")
    p.click("button:has-text('فلاتر متقدمة')"); p.wait_for_selector(".filters-panel")
    p.click(".filters-panel label:has-text('بدون تكلفة') input")
    today = time.strftime("%Y-%m-%d", time.gmtime())   # the mock stamps rows in UTC
    p.fill(".filters-panel label:has-text('أُضيف من') input", today)
    # added today from the uploaded file → no cost yet
    p.wait_for_function("document.querySelectorAll('table tbody tr').length >= 1 && !document.querySelector('.table-wrap.dim') && [...document.querySelectorAll('table tbody tr')].every((r) => r.innerText.includes('بدون تكلفة')) && document.querySelector('.filter-summary').innerText.includes('تاريخ الإضافة')")
    p.wait_for_timeout(300)
    rows = p.locator("table tbody tr").count()
    assert p.locator("table tbody tr:has-text('N90000001A')").count() == 1, p.inner_text("table")
    summary = p.inner_text(".filter-summary"); assert "بها مشكلات" in summary and "بدون تكلفة" in summary and today in summary, summary
    p.screenshot(path=f"{OUT}/10a_catalog_filters.png", full_page=False)
    with p.expect_download() as dl: p.click(".export-btns button:has-text('Excel')")
    fx = f"{OUT}/catalog_filtered.xlsx"; dl.value.save_as(fx)
    wbx = openpyxl.load_workbook(fx); assert wbx.sheetnames == ["Data", "Filters"], wbx.sheetnames
    data = list(wbx["Data"].values); assert data[0][0] == "SKU" and len(data) - 1 == rows, (len(data), rows)
    flt = " ".join(str(c) for r in wbx["Filters"].values for c in r if c); assert "بدون تكلفة" in flt and today in flt, flt
    with p.expect_download() as dl: p.click(".export-btns button:has-text('CSV')")
    fc = f"{OUT}/catalog_filtered.csv"; dl.value.save_as(fc)
    raw_csv = open(fc, encoding="utf-8").read(); assert raw_csv.startswith("\ufeffSKU,") and raw_csv.count("\n") == rows, raw_csv[:200]
    p.click("button:has-text('مسح الفلاتر')")
    # quick chip: cost changed in the last 30 days (by the product's cost update date)
    p.click("button:has-text('تكلفتها اتغيرت آخر 30 يوم')"); wait_text(p, ".filter-summary", "تاريخ تحديث التكلفة")
    assert p.locator("nav a:has-text('سجل التعديلات')").count() == 0, "no site-made edit history page"
    # exports page: Excel and CSV for every report
    p.goto(URL + "#/exports"); p.wait_for_selector("text=الكتالوج كامل")
    with p.expect_download() as dl: p.click("[aria-label='الكتالوج كامل'] button:has-text('Excel')")
    path = f"{OUT}/export_full.xlsx"; dl.value.save_as(path)
    with p.expect_download() as dl2: p.click("[aria-label='سجل التكلفة'] button:has-text('Excel')")
    dl2.value.save_as(f"{OUT}/export_history.xlsx")
    with p.expect_download() as dl3: p.click("[aria-label='المنتجات التي بها مشكلات'] button:has-text('CSV')")
    fp_ = f"{OUT}/problems.csv"; dl3.value.save_as(fp_)
    prob = open(fp_, encoding="utf-8").read(); assert "Problems" in prob.splitlines()[0] and "بدون تكلفة" in prob, prob[:300]
    assert p.locator("[aria-label='تقرير تاريخ التعديلات']").count() == 0
    p.screenshot(path=f"{OUT}/08_exports.png")
    # settings
    p.goto(URL + "#/settings"); p.wait_for_selector(".pricing-settings")   # opens on the pricing tab
    assert p.locator(".settings-tabs button").all_inner_texts() == ["التسعير", "المشترين", "أقسام الفريق", "الإشعارات", "صحة النظام", "المستخدمين"]
    assert p.locator("h2:has-text('المشترين')").count() == 0 and p.locator("h2:has-text('المستخدمين')").count() == 0, "one section per tab"
    # users are the employees now: managed from شؤون الموظفين, the tab only points there and keeps the log
    p.click(".settings-tabs button:has-text('المستخدمين')"); p.wait_for_selector("h2:has-text('المستخدمين = الموظفين')")
    assert p.locator(".invite-form").count() == 0 and p.locator(".users-table").count() == 0
    p.click(".settings-tabs button:has-text('المشترين')"); p.wait_for_selector("input[aria-label='اسم مشتري جديد']")
    p.fill("input[aria-label='اسم مشتري جديد']", "مشتري جديد"); p.click("text=إضافة"); p.wait_for_selector("td:has-text('مشتري جديد')")
    # link an existing Odoo buyer name to an employee: he shows under the Noon team with that name
    p.select_option("select[aria-label='اربط مشتري جديد بموظف']", label="أحمد (نون)")
    wait_loc(p, "table[aria-label='مشترين نون'] tr:has-text('مشتري جديد')", "أحمد")
    p.click("table[aria-label='مشترين نون'] tr:has-text('مشتري جديد') button:has-text('فك الربط')")
    p.wait_for_selector("select[aria-label='اربط مشتري جديد بموظف']")
    p.click(".chips button:has-text('أمازون')"); p.wait_for_selector("td:has-text('سارة')")
    p.screenshot(path=f"{OUT}/09_settings.png", full_page=True)
    # vendor + cost from outside the team (accepted, with a note, not on the review page)
    p.goto(URL + "#/product/N40292817A"); p.wait_for_selector(".vendor-name")
    assert "مؤسسة الأرجان للتجارة" in p.inner_text(".vendor-name")
    p.goto(URL + "#/product/N40292817B"); go_tab(p, "السجل"); p.wait_for_selector("text=سجل تغييرات التكلفة")
    p.wait_for_selector("td:has-text('مؤسسة الأرجان للتجارة')")   # vendor column in the cost history
    p.goto(URL + "#/product/N60000009A"); p.wait_for_selector(".outside-note")
    note = p.inner_text(".outside-note")
    assert "مفيش طلب شراء من فريق Noon" in note and "60" in note
    assert "Guangzhou Beauty Tools Co." in p.inner_text(".vendor-name")
    assert p.locator(".page-head .badge-info").count() + p.locator(".badge-info").count() >= 1
    p.screenshot(path=f"{OUT}/13_outside_team.png", full_page=True)
    p.goto(URL + "#/review"); p.wait_for_selector("table tbody tr")
    assert p.locator("text=N60000009A").count() == 0
    # ---------------- Noon: product page (offer, 30 days, Buy Box, stock, chart, history like "سجل المنتج")
    p.goto(URL + "#/product/N40292817A"); go_tab(p, "السجل", "تغييرات نون"); p.wait_for_selector("[aria-label='سجل المنتج على نون'] table tbody tr")
    go_tab(p, "نون"); noon = p.inner_text("[aria-label='على نون']")
    for t in ["مبيعات آخر 30 يوم", "42", "صاحب الـ Buy Box", "مخزون FBN", "18", "▲ 40%", "متوسط الصافي للقطعة", "42.01"]:
        assert t in noon, (t, noon)
    go_tab(p, "السجل", "تغييرات نون"); hist = p.locator("[aria-label='سجل المنتج على نون'] table tbody tr"); assert hist.count() == 7, hist.count()
    assert "متقاسم الـ Buy Box" in p.inner_text("[aria-label='سجل المنتج على نون']")
    p.click("[aria-label='سجل المنتج على نون'] button:has-text('الـ Buy Box (2)')")
    p.wait_for_function("document.querySelectorAll(\"[aria-label='سجل المنتج على نون'] table tbody tr\").length === 2")
    p.click("[aria-label='سجل المنتج على نون'] button:has-text('السعر والعروض (3)')")
    p.wait_for_function("document.querySelectorAll(\"[aria-label='سجل المنتج على نون'] table tbody tr\").length === 3")
    assert "55.00 ر.س" in p.inner_text("[aria-label='سجل المنتج على نون'] table"), "sale price in words"
    with p.expect_download() as dl: p.click("[aria-label='سجل المنتج على نون'] button:has-text('Excel')")
    fh = f"{OUT}/noon_history_product.xlsx"; dl.value.save_as(fh)
    hd = list(openpyxl.load_workbook(fh)["Data"].values)
    assert list(hd[0]) == ["SKU", "الباركود", "Product Name", "Day", "Item", "From", "To"] and len(hd) == 4 and hd[1][0] == "N40292817A", hd
    assert hd[1][1] == "6281000000011", "every sheet: the barcode beside the SKU"
    go_tab(p, "نون"); p.wait_for_selector(".noon-chart svg g:nth-of-type(85)")
    p.hover(".noon-chart svg g:nth-of-type(85)"); wait_text(p, ".chart-tip", "اتباع")
    assert "عن الفترة اللي قبلها" in p.inner_text(".range-sum")
    # any period: a year goes weekly, a custom range follows the dates
    p.click(".range-bar button:has-text('سنة')"); wait_text(p, ".noon-chart", "كل عمود = أسبوع")
    assert p.locator(".noon-chart svg g").count() in (53, 54)
    p.click(".range-bar button:has-text('امبارح')"); p.wait_for_function("document.querySelectorAll('.noon-chart svg g').length === 1")
    p.click(".range-bar button:has-text('فترة تختارها')"); p.fill(".range-custom label:has-text('من') input", "2026-11-01"); p.fill(".range-custom label:has-text('لـ') input", "2026-11-10")
    p.wait_for_function("document.querySelectorAll('.noon-chart svg g').length === 10")
    p.screenshot(path=f"{OUT}/15_product_noon.png", full_page=True)
    p.goto(URL + "#/catalog"); p.click(".chips .chip:has-text('تكلفة مثبتة')"); p.wait_for_selector(".tag-pin:not(.tag-qty-pin)")
    assert p.locator("table tbody tr").count() == p.locator(".tag-pin:not(.tag-qty-pin)").count() >= 2
    p.goto(URL + "#/review"); p.click(".rv-seg button:has-text('مثبتة')"); p.wait_for_selector(".pinned-table tbody tr")
    assert p.locator(".pinned-table tr.row-warn").count() >= 1 and "+12%" in p.inner_text(".pinned-table")
    p.screenshot(path=f"{OUT}/16b_pinned.png", full_page=True)
    first = p.inner_text(".pinned-table tbody tr >> nth=0 >> td >> nth=0").strip()
    p.goto(URL + f"#/product/{first}"); wait_text(p, ".pin-notice", "التكلفة دي مثبتة يدوي")
    p.goto(URL + "#/review"); p.click(".rv-seg button:has-text('مثبتة')"); p.wait_for_selector(".pinned-table tbody tr")
    n_pin = p.locator(".pinned-table tbody tr").count()
    p.once("dialog", lambda d: d.accept()); p.locator(".pinned-table tbody tr >> nth=0 >> button:has-text('ألغِ التثبيت')").click()
    p.wait_for_function(f"document.querySelectorAll('.pinned-table tbody tr').length === {n_pin - 1}")
    p.goto(URL + "#/product/N70000003A"); wait_text(p, ".prod-head", "N70000003A"); go_tab(p, "نون"); wait_text(p, "[aria-label='على نون']", "لسه ما اتفحصش على نون")
    p.goto(URL + "#/product/N60000001A"); go_tab(p, "نون"); wait_text(p, "[aria-label='على نون']", "اختفى من كتالوج نون")
    # ---------------- Noon: not live + Noon's reasons, for products outside the live catalog too
    p.goto(URL + "#/product/N50011999A"); wait_text(p, ".prod-head", "N50011999A"); go_tab(p, "نون"); wait_text(p, "[aria-label='حالة المنتج على نون']", "Brand restricted")
    st = p.inner_text("[aria-label='حالة المنتج على نون']")
    for t in ["مش Live على نون", "Brand restricted", "Brand approval needed", "INVALID_BRAND", "QC مرفوض: Wrong image", "خانة ناقصة: size", "اكتمال المحتوى"]:
        assert t in st, (t, st)
    p.screenshot(path=f"{OUT}/18_noon_problem.png", full_page=True)
    p.goto(URL + "#/product/N60000001A"); wait_text(p, ".prod-head", "N60000001A"); go_tab(p, "نون"); wait_text(p, "[aria-label='حالة المنتج على نون']", "Out of stock")
    assert "Out of stock" in p.inner_text("[aria-label='حالة المنتج على نون']")
    go_tab(p, "السجل", "تغييرات نون"); wait_text(p, "[aria-label='سجل المنتج على نون']", "سبب المشكلة على نون")
    p.goto(URL + "#/catalog"); p.wait_for_selector("table tbody tr")
    p.click(".chips .chip:has-text('مش Live')"); wait_text(p, ".filter-summary", "فيه مشكلة على نون")
    p.wait_for_function("!document.querySelector('.table-wrap.dim') && document.querySelectorAll('table tbody tr').length === 2")
    assert "Brand restricted" in p.inner_text("table") and "Out of stock" in p.inner_text("table")
    p.screenshot(path=f"{OUT}/19_catalog_noon_problems.png")
    with p.expect_download() as dl: p.click(".export-btns button:has-text('CSV')")
    fq = f"{OUT}/noon_problems.csv"; dl.value.save_as(fq)
    qq = open(fq, encoding="utf-8").read(); assert "Noon Problem" in qq.splitlines()[0] and "Brand restricted" in qq, qq[:300]
    p.click("button:has-text('كل المنتجات')")
    # ---------------- Noon: catalog columns, quick chips, filters, sorts, export
    p.goto(URL + "#/catalog"); p.wait_for_selector("table tbody tr")
    p.wait_for_function("!document.querySelector('.table-wrap.dim') && document.querySelectorAll('table tbody tr').length > 10")
    assert "مبيعات 30 يوم" in p.inner_text("table thead") and "مش على نون" in p.inner_text("table")
    assert p.locator("table tbody tr:has-text('N50011999A') .noon-problem").count() == 1
    p.click("button:has-text('مش صاحب الـ Buy Box')"); wait_text(p, ".filter-summary", "مش صاحب الـ Buy Box")
    p.wait_for_function("!document.querySelector('.table-wrap.dim') && document.querySelectorAll('table tbody tr').length > 0 && !document.querySelector('table').innerText.includes('N40292817A')")
    assert p.locator("table tbody tr:has-text('N50011223A')").count() == 1 and p.input_value("select[aria-label='الترتيب']") == "buy_box"
    assert p.locator("table tbody tr .bb.badge-ok").count() == 0 and p.locator("table tbody tr .bb").count() > 0, "only products that don't own the Buy Box"
    p.click("button:has-text('ما بيبعش (30 يوم)')"); wait_text(p, ".filter-summary", "ما باعش ولا قطعة")
    p.wait_for_function("!document.querySelector('.table-wrap.dim') && document.querySelector('table tbody tr') && document.querySelector('table').innerText.includes('N40292817B')")
    p.click("button:has-text('كل المنتجات')")
    if p.locator(".filters-panel").count() == 0: p.click("button:has-text('فلاتر متقدمة')")
    p.wait_for_selector(".filters-panel")
    p.select_option(".filters-panel label:has-text('المبيعات') select", "down")
    p.select_option(".filters-panel label:has-text('مخزون FBN') select", "in")
    wait_text(p, ".filter-summary", "مبيعاته قلّت"); wait_text(p, ".filter-summary", "ليه مخزون FBN")
    p.wait_for_function("!document.querySelector('.table-wrap.dim') && document.querySelector('table') && document.querySelector('table').innerText.includes('N50011223A') && !document.querySelector('table').innerText.includes('N40292817B')")
    p.screenshot(path=f"{OUT}/16_catalog_noon_filters.png")
    with p.expect_download() as dl: p.click(".export-btns button:has-text('Excel')")
    fn = f"{OUT}/catalog_noon.xlsx"; dl.value.save_as(fn)
    cd = list(openpyxl.load_workbook(fn)["Data"].values); head = list(cd[0])
    for col in ["Units (30 days)", "Buy Box %", "Buy Box", "FBN Stock", "On Noon"]: assert col in head, head
    flt = " ".join(str(c) for r in openpyxl.load_workbook(fn)["Filters"].values for c in r if c); assert "مبيعاته قلّت" in flt, flt
    p.click("button:has-text('مسح الفلاتر')")
    p.select_option("select[aria-label='الترتيب']", "units_30")
    p.wait_for_function("!document.querySelector('.table-wrap.dim') && document.querySelector('table tbody tr') && document.querySelector('table tbody tr').innerText.includes('N40292817A')")
    # ---------------- Noon reports
    p.goto(URL + "#/exports"); p.wait_for_selector("text=سجل نون كامل")
    with p.expect_download() as dl: p.click("[aria-label='سجل نون كامل'] button:has-text('Excel')")
    fa = f"{OUT}/noon_history_all.xlsx"; dl.value.save_as(fa)
    ha = list(openpyxl.load_workbook(fa)["Data"].values); assert len(ha) == 12 and ha[0][0] == "SKU", len(ha)
    with p.expect_download() as dl: p.click("[aria-label='مش صاحب الـ Buy Box'] button:has-text('CSV')")
    fb = f"{OUT}/not_buy_box.csv"; dl.value.save_as(fb)
    nb = open(fb, encoding="utf-8").read(); assert "N50011223A" in nb and "N40292817A" not in nb, nb[:300]
    # pricing: the manager's calculator on the product page (base price, current price, try box, corrections)
    def brute(cost, k, r1, lim, r2, u, o, t=.15):
        for c in range(1, 100000):
            S = c / 100; R = S / k
            ref = max(S * (r2 if lim is not None and S > lim else r1) / 100, 1)
            prof = R - (cost + ref + (u if S < 25 else o) + R * .043 + R * .012 + R * .005 + R * .01)
            if prof >= t * R - 1e-9: return S
    exp = brute(16.65,   # 18.5 less the 10 % set on its 2-pack sibling (same barcode)
    1.15, 9, 50, 12.5, 7.2, 9.2)
    p.goto(URL + "#/product/N40292817A"); p.wait_for_selector(".pricing-panel .price-value")
    wait_text(p, ".pricing-panel .price-box.main", f"{exp:,.2f}")
    assert "العناية بالشعر" in p.inner_text(".pricing-inputs") and "خاضع 15%" in p.inner_text(".pricing-inputs")
    p.fill(".try-box input[placeholder='مثلاً 10']", "10")
    wait_text(p, ".try-box", "السعر:")
    assert f"{brute(16.65, 1.15, 9, 50, 12.5, 7.2, 9.2, .10):,.2f}" in p.inner_text(".try-box"), p.inner_text(".try-box")
    p.fill(".try-box input[step='0.05']", "38")
    wait_text(p, ".try-box", "ربح ")
    p.screenshot(path=f"{OUT}/20_pricing.png", full_page=True)
    p.reload(); p.wait_for_selector(".pricing-panel .price-value")
    assert p.input_value(".try-box input[placeholder='مثلاً 10']") == "", "the try box is never saved"
    p.click("button:has-text('تعديل الفئة / الحجم / الضريبة')"); p.wait_for_selector(".pricing-panel form.inline-edit select")
    p.select_option(".pricing-panel form.inline-edit select >> nth=0", "other"); p.click(".pricing-panel form.inline-edit button.btn-primary")
    wait_text(p, ".pricing-inputs", "كل الفئات الأخرى"); wait_text(p, ".pricing-inputs", "متعدّل يدوي")
    wait_text(p, ".pricing-panel", "سجل تعديلات التسعير")
    wait_text(p, ".pricing-panel .price-box.main", f"{brute(18.5, 1.15, 14, None, 14, 7.2, 9.2):,.2f}")   # the reload above resets the mock (no sibling discount)
    # catalog: price columns, "below target" chip, the filter
    p.goto(URL + "#/catalog"); p.wait_for_selector("table tbody tr")
    head = p.inner_text("table thead")
    assert "الربح الحالي" in head and "أقل سعر للهدف" not in head and "سعر الوحدة" not in head, head
    assert "نوع الخصم" not in head and "آخر تحديث تكلفة" not in head, head
    # a product with a discount shows it next to its final cost
    assert p.locator("table tbody .tag-discount").count() >= 1, "discount tag next to the cost"
    # columns picker: show a hidden column, it stays after a reload, then back to the default
    p.click(".col-picker button"); p.wait_for_selector(".col-picker-menu")
    p.check(".col-picker-menu label:has-text('سعر الوحدة (Odoo)') input")
    p.wait_for_function("document.querySelector('table thead').innerText.includes('سعر الوحدة')")
    p.uncheck(".col-picker-menu label:has-text('الباركود') input")
    p.wait_for_function("!document.querySelector('table thead').innerText.includes('الباركود')")
    assert p.locator(".col-picker-menu label:has-text('المنتج') input").is_disabled(), "the product (name + SKU) can't be hidden"
    p.screenshot(path=f"{OUT}/20b_columns_picker.png")
    p.reload(); p.wait_for_selector("table tbody tr")
    head = p.inner_text("table thead")
    assert "سعر الوحدة" in head and "الباركود" not in head, f"choice kept after reload: {head}"
    cells = p.locator("table tbody tr >> nth=0").locator("td").count()
    assert cells == p.locator("table thead th").count(), "every row has one cell per shown column"
    p.click(".col-picker button"); p.click(".col-picker-menu button:has-text('الافتراضي')")
    p.wait_for_function("!document.querySelector('table thead').innerText.includes('سعر الوحدة')")
    p.keyboard.press("Escape")
    p.click("button:has-text('سعره أقل من الهدف')")
    p.wait_for_function("!document.querySelector('.table-wrap.dim') && (document.querySelector('table tbody tr') || document.querySelector('.empty'))")
    p.screenshot(path=f"{OUT}/21_below_target.png")
    # movement: dashboard counts → catalog filter; columns; chips; product section
    p.goto(URL + "#/"); p.wait_for_selector(".movement-summary .chip")
    p.screenshot(path=f"{OUT}/23_dashboard_movement.png", full_page=True)
    p.click(".movement-summary .chip:has-text('ركود عالي')")
    p.wait_for_selector("table tbody tr"); wait_text(p, ".filter-summary", "ركود عالي")
    assert all("ركود عالي" in t for t in p.locator("table tbody tr td:nth-child(17)").all_inner_texts()), "only high stagnation"
    p.goto(URL + "#/catalog"); p.wait_for_selector("table tbody tr")
    assert "النمو" in p.inner_text("table thead") and "الركود" in p.inner_text("table thead")
    p.click("button:has-text('راكد')")
    p.wait_for_function("!document.querySelector('.table-wrap.dim') && (document.querySelector('table tbody tr') || document.querySelector('.empty'))")
    p.screenshot(path=f"{OUT}/24_catalog_stagnant.png")
    p.locator("table tbody tr").first.click(); go_tab(p, "حركة المنتج"); p.wait_for_selector(".movement-panel .mv-t")
    assert "الركود" in p.inner_text(".movement-panel") and "الإجراء" in p.inner_text(".movement-panel")
    p.locator(".movement-panel").screenshot(path=f"{OUT}/25_product_movement.png")
    # settings: the admin changes the target, others only see it
    p.goto(URL + "#/settings"); p.wait_for_selector(".pricing-settings input")
    p.fill(".pricing-settings input >> nth=0", "20"); p.click(".pricing-settings button.btn-primary")
    wait_text(p, ".pricing-settings", "اتحسبت من جديد"); wait_text(p, ".pricing-settings", "سجل التغييرات")
    p.screenshot(path=f"{OUT}/22_pricing_settings.png", full_page=True)

    # mobile
    pm = page_with(b, w=390, h=844); pm.goto(URL + "#/catalog"); pm.wait_for_selector("table tbody tr")
    pm.screenshot(path=f"{OUT}/10_mobile.png")
    pm.goto(URL + "#/product/N40292817A"); go_tab(pm, "السجل", "تغييرات نون"); pm.wait_for_selector("[aria-label='سجل المنتج على نون'] table")
    assert pm.evaluate("document.documentElement.scrollWidth <= window.innerWidth + 1"), "no sideways scroll on the phone"
    pm.screenshot(path=f"{OUT}/17_mobile_noon.png", full_page=True)
    # viewer: no import, no edits
    pv = page_with(b, {"mockRole": "viewer"}); pv.wait_for_selector(".stat-value")
    assert pv.locator("text=استيراد كتالوج Noon").count() == 0
    assert pv.locator("button:has-text('مزامنة الآن')").count() == 0
    pv.goto(URL + "#/product/N40292817A"); pv.wait_for_selector(".cost-final")
    assert pv.locator(".edit-pen").count() == 0 and pv.locator("form.inline-edit").count() == 0, "viewer: no pencils"
    pv.goto(URL + "#/import"); pv.wait_for_selector("text=ليس لديك صلاحية استيراد")
    assert pv.locator("button:has-text('تعديل الفئة / الحجم / الضريبة')").count() == 0, "viewer: no pricing corrections"
    pv.goto(URL + "#/settings/access"); pv.wait_for_selector("h2:has-text('صلاحياتك')"); assert pv.locator(".invite-form").count() == 0
    assert pv.locator(".settings-tabs button:has-text('المستخدمون')").count() == 0
    pv.goto(URL + "#/settings/users"); pv.wait_for_selector(".pricing-settings input")   # not theirs → pricing
    assert pv.locator(".pricing-settings input:not([disabled])").count() == 0, "viewer: settings read-only"
    assert pv.locator(".pricing-settings button.btn-primary").count() == 0
    # editor with limited permissions: only matching pencils / buttons
    pe = page_with(b, {"mockRole": "editor", "mockPerms": '["edit_quantity_discount"]'}); pe.wait_for_selector(".stat-value")
    assert pe.locator("button:has-text('مزامنة الآن')").count() == 0 and pe.locator("nav >> text=استيراد كتالوج Noon").count() == 0
    pe.goto(URL + "#/product/N40292817A"); pe.wait_for_selector(".cost-final")
    assert pe.locator("button[aria-label='تعديل عدد القطع']").count() == 1 and pe.locator("button[aria-label='تعديل الخصم']").count() == 1
    assert pe.locator(".edit-pen").count() == 2, pe.locator(".edit-pen").count()
    assert pe.locator(".ph-actions button:has-text('مزامنة Odoo')").count() == 0
    pe.wait_for_selector(".pricing-panel .price-value")
    assert pe.locator("button:has-text('تعديل الفئة / الحجم / الضريبة')").count() == 0, "editor without «edit details»"
    pe.goto(URL + "#/settings/access"); pe.wait_for_selector("h2:has-text('صلاحياتك')"); wait_text(pe, "main", "تعديل عدد القطع والخصم")
    # team tasks: a viewer follows everything but changes nothing
    pv.goto(URL + "#/team/work?view=all"); pv.wait_for_selector(".task-card")
    pv.locator(".task-card >> nth=0").locator(".task-head").click()
    assert pv.locator(".task-actions").count() == 0 and pv.locator(".comment-form").count() == 0, "viewer: read only"
    assert pv.locator("button:has-text('+ مهمة عامة')").count() == 0
    assert pv.locator(".page-tabs button:has-text('المتابعة')").count() == 1, "the follower sees the manager view"
    # team tasks: an editor without team permissions follows their own work only
    pe.goto(URL + "#/team/work?view=all"); pe.wait_for_selector(".task-card")
    assert pe.locator("button:has-text('+ مهمة عامة')").count() == 0, "no team_send"
    assert pe.locator(".page-tabs button:has-text('المتابعة')").count() == 0, "no team_manage"
    # Noon team tools: an editor can read the lists but not change the settings
    pe.goto(URL + "#/noon-tools/restock"); pe.wait_for_selector("table tbody tr")
    assert pe.locator(".tool-settings button:has-text('تعديل')").count() == 0, "editor can't change restock settings"
    # Noon team tools (admin): four tabs, filters, settings, export
    p.goto(URL + "#/noon-tools/restock"); p.wait_for_selector("table tbody tr"); wait_text(p, ".tool-settings", "تكفي 60 يوم")
    total = p.locator("table tbody tr").count()
    p.click(".chips button:has-text('خلص مخزونها')"); p.wait_for_timeout(200)
    assert 0 < p.locator("table tbody tr").count() < total, "restock filter"
    assert all("خلص" in t for t in p.locator("table tbody tr td:nth-child(4)").all_inner_texts()), "only out of stock"
    p.click(".chips button:has-text('مفيش بيانات كفاية')"); p.wait_for_timeout(200)
    assert all("مفيش بيانات" in t for t in p.locator("table tbody tr td:nth-child(4)").all_inner_texts()), "no clean stretch"
    p.click(".chips button:has-text('الكل')")
    assert "من " in p.inner_text("table tbody tr >> nth=0 >> td >> nth=5") or "—" in p.inner_text("table tbody tr >> nth=0 >> td >> nth=5"), "the speed says its window"
    assert p.locator(".chips button:has-text('هتخلص خلال 30 يوم')").count() == 1, "the check's «قرب يخلص» days"
    p.click(".tool-settings button:has-text('تعديل')")
    assert p.locator(".tool-settings-form input").count() == 1, "one setting left"
    p.fill(".tool-settings-form label:has-text('توصل مخزون نون') input", "12"); p.click(".tool-settings-form button.btn-primary")
    wait_text(p, ".tool-settings", "آخر 12 يوم")
    p.click(".tool-settings button:has-text('تعديل')")
    p.fill(".tool-settings-form label:has-text('توصل مخزون نون') input", "100"); p.click(".tool-settings-form button.btn-primary")
    wait_text(p, ".tool-settings-form", "لازم تكون بين")
    p.click(".tool-settings-form button:has-text('إلغاء')")
    with p.expect_download() as dl:
        p.click(".export-btns button:has-text('CSV')")
    assert dl.value.suggested_filename.startswith("noon-restock"), dl.value.suggested_filename
    p.screenshot(path=f"{OUT}/30_tools_restock.png")
    # pick restock rows → «ابعت للتخزين» sends them as items to «التوريد والتخزين»
    assert p.locator(".toolbar button:has-text('ابعت للتخزين')").is_disabled()
    p.locator("table tbody tr input[type=checkbox]:not([disabled]) >> nth=0").check()
    p.locator("table tbody tr input[type=checkbox]:not([disabled]) >> nth=1").check()
    assert p.locator("tr.row-picked").count() == 2 and p.url.endswith("noon-tools/restock"), "checkbox doesn't open the product"
    p.click(".toolbar button:has-text('ابعت للتخزين (2)')"); p.wait_for_selector(".send-team select")
    assert p.locator(".send-team select >> nth=0 >> option:checked").inner_text() == "التوريد والتخزين"
    assert "صالة العرض" in p.inner_text(".send-preview") or "يتشتري" in p.inner_text(".send-preview")
    p.screenshot(path=f"{OUT}/30b_send_to_team.png")
    p.click(".send-team button:has-text('ابعت 2 منتج')"); wait_text(p, ".send-result", "اتبعت 2 بند")
    p.click(".send-result button:has-text('تمام')")
    # stock decisions overview: tab counts, KPIs, the value chart (30/90/سنة), categories
    p.goto(URL + "#/noon-tools"); p.wait_for_selector(".st-kpi.dark"); p.wait_for_selector(".st-tabs button:has-text('التوريد') em")
    p.wait_for_selector(".st-area svg"); p.click(".st-seg button:has-text('30')"); p.wait_for_selector(".st-cat")
    p.screenshot(path=f"{OUT}/30c_stock_overview.png", full_page=True)
    p.goto(URL + "#/noon-tools/restock"); p.wait_for_selector("table tbody tr")
    p.click(".st-tabs button:has-text('المخزون في نون')"); p.wait_for_selector(".line-chart svg")
    wait_text(p, ".stats", "القيمة بالتكلفة"); assert p.locator(".line-chart .lc-dot").count() >= 2
    p.hover(".line-chart svg", position={"x": 300, "y": 80}); p.wait_for_selector(".lc-tip")
    p.screenshot(path=f"{OUT}/31_tools_stock.png", full_page=True)
    p.click(".st-tabs button:has-text('العجز')"); p.wait_for_selector("table tbody tr")
    assert all(t.strip().startswith("-") for t in p.locator("table tbody tr td:nth-child(9) > bdi").all_inner_texts()), "shortage rows are negative"
    p.click(".chips button:has-text('زيادة عن المتوقع')"); p.wait_for_timeout(200)
    assert all(t.strip().startswith("+") for t in p.locator("table tbody tr td:nth-child(9) > bdi").all_inner_texts()), "excess rows"
    p.click(".st-tabs button:has-text('طلب إعلانات')"); p.wait_for_selector("table tbody tr")
    p.click(".chips button:has-text('راكد')"); p.wait_for_timeout(200)
    assert all("ركود" in t for t in p.locator("table tbody tr td:nth-child(3)").all_inner_texts()), "stagnant group"
    p.locator("table tbody tr >> nth=0").click(); p.wait_for_selector(".prod-head")   # row opens the product
    # liquidation: by locked value, filter, send picked rows as one task
    p.goto(URL + "#/noon-tools/liquidation"); p.wait_for_selector("table tbody tr")
    vals = [float(x.replace(",", "")) for x in p.locator("table tbody tr td:nth-child(5)").all_inner_texts() if x.strip()[:1].isdigit()]
    assert vals == sorted(vals, reverse=True), "ordered by locked value"
    p.click(".chips button:has-text('مش Live')"); p.wait_for_timeout(150)
    assert all("صلّح الليستنج" in x for x in p.locator("table tbody tr td:last-child").all_inner_texts())
    p.click(".chips button:has-text('خصم')"); p.locator("table tbody tr input[type=checkbox] >> nth=0").check()
    p.click(".toolbar button:has-text('ابعت لمهام الفريق (1)')"); p.wait_for_selector(".send-team select")
    assert p.locator(".send-team select >> nth=0 >> option:checked").inner_text() == "التصفية" and "نزّل السعر" in p.inner_text(".send-preview")
    p.click(".send-team button[aria-label='اقفل']")
    # new products not selling: reasons, days
    p.goto(URL + "#/noon-tools/new"); p.wait_for_selector("table tbody tr")
    n14 = p.locator("table tbody tr").count(); p.select_option(".toolbar select", "60"); p.wait_for_timeout(300)
    assert p.locator("table tbody tr").count() < n14, "60 days → fewer"
    # expiry: add by hand, import a file, delete
    p.goto(URL + "#/noon-tools/expiry"); p.wait_for_selector(".expiry-form")
    p.fill(".expiry-form input >> nth=0", "N81005X"); p.fill(".expiry-form input[type=date]", "2030-01-15"); p.fill(".expiry-form input[type=number]", "9")
    p.click(".expiry-form button:has-text('سجّل')"); wait_text(p, ".alert-ok", "اتضاف 1 صف")
    p.click(".chips button:has-text('الكل')"); p.wait_for_selector("tr:has-text('N81005X')")
    import tempfile, os
    xp = os.path.join(tempfile.mkdtemp(), "exp.csv")
    with open(xp, "w", encoding="utf-8") as fh:
        fh.write("SKU,Expiry date,Qty\nN81006X,20/03/2031,4\nGHOST-1,2031-01-01,2\n")
    p.set_input_files(".expiry-form input[type=file]", xp); wait_text(p, ".alert-ok", "مش لاقي في الكتالوج: GHOST-1")
    p.wait_for_selector("tr:has-text('N81006X')"); assert "2031" in p.inner_text("tr:has-text('N81006X')"), "dd/mm/yyyy read as 2031-03-20"
    p.locator("tr:has-text('N81005X') button:has-text('امسح')").click(); p.wait_for_selector("tr:has-text('N81005X')", state="detached")
    p.screenshot(path=f"{OUT}/33_tools_expiry.png", full_page=True)
    # profit & prices: campaign check from pasted lines
    p.goto(URL + "#/profit/campaign"); p.wait_for_selector(".campaign-input")
    p.fill(".campaign-input textarea", "N40292817A | 49.95\nN40292817B | 30\nNOPE | 10")
    p.click("button:has-text('افحص 3 منتج')"); p.wait_for_selector("table tbody tr")
    assert p.locator("tr.row-bad").count() == 1 and "هتخسر" in p.inner_text("tr.row-bad"), "loss flagged"
    assert "مش في الكتالوج" in p.inner_text("table"), "unknown SKU"
    with p.expect_download() as dl:
        p.click(".export-btns button:has-text('Excel')")
    assert dl.value.suggested_filename.startswith("campaign-check")
    # the rule: a 40 % floor for this check → the good price falls under it, with the lowest allowed price
    p.fill("input[aria-label='أقل هامش مسموح']", "40")
    p.click("button:has-text('افحص 3 منتج')"); p.wait_for_timeout(400)
    assert "تحت القاعدة" in p.inner_text("table") and "أقل سعر مسموح" in p.inner_text("table thead"), p.inner_text("table")
    p.click("button:has-text('احفظها كقاعدة ثابتة')"); wait_text(p, ".camp-rule", "اتحفظت القاعدة")
    p.click(".page-tabs button:has-text('الربح الحقيقي')"); p.wait_for_selector("table tbody tr")
    p.click(".page-tabs button:has-text('فحص أسعار')"); p.wait_for_selector(".camp-rule")
    p.wait_for_function("document.querySelector(\"input[aria-label='أقل هامش مسموح']\").value === '40'")
    p.fill("input[aria-label='أقل هامش مسموح']", "1"); p.click("button:has-text('احفظها كقاعدة ثابتة')"); wait_text(p, ".camp-rule", "اتحفظت القاعدة")
    p.click(".page-tabs button:has-text('الربح الحقيقي')"); p.wait_for_selector("table tbody tr")
    p.click(".chips button:has-text('90 يوم')"); p.wait_for_timeout(300); assert p.locator("table tbody tr").count() > 5
    p.click(".page-tabs button:has-text('المرتجعات')"); p.wait_for_selector("table tbody tr")
    p.check(".toolbar input[type=checkbox]"); p.wait_for_timeout(150)
    assert p.locator("table tbody tr").count() >= 1 and p.locator("table tbody tr:not(.row-bad)").count() == 0, "unusual only"
    p.click(".page-tabs button:has-text('زيادة التكلفة')"); p.wait_for_selector("table tbody tr")
    p.locator("table tbody tr input[type=checkbox] >> nth=0").check(); p.click(".toolbar button:has-text('ابعت لمهام الفريق (1)')")
    p.wait_for_selector(".send-team select"); assert p.locator(".send-team select >> nth=0 >> option:checked").inner_text() == "تعديل السعر"
    p.select_option(".send-team select >> nth=1", label="حسين شوقي")
    p.click(".send-team button:has-text('ابعت 1 منتج')"); wait_text(p, ".send-result", "اتخطّى لأنه مفتوح أصلًا")
    p.click(".send-result button:has-text('تمام')")
    # ---------------- work items by section: my sections, take from the queue, submit with steps, review, rules
    p.goto(URL + "#/team"); p.wait_for_selector(".sec-tile")
    assert p.locator(".page-tabs button[aria-selected=true]:has-text('شغلي')").count() == 1
    wait_text(p, ".sec-tiles", "تعديل السعر"); assert p.locator(".sec-tile.active").count() == 1
    p.click(".sec-tile:has-text('تعديل السعر')")
    back = p.locator(".item-card:has-text('N50011223A')"); back.wait_for()
    assert "رجع: السعر على نون ماتغيرش" in back.inner_text(), "returned item shows the reason on top"
    assert p.locator(".item-card >> nth=0").inner_text().find("N50011223A") >= 0, "returned first"
    back.locator(".task-head").click(); back.locator(".before-now").wait_for()
    back.locator("button:has-text('ابدأ')").click(); back.locator(".badge:has-text('شغال عليه')").wait_for()
    back.locator("button:has-text('تم التسليم')").click()
    assert back.locator(".task-form button:has-text('تم التسليم')").is_disabled(), "steps must be ticked first"
    for k in range(back.locator(".steps input[type=checkbox]").count()): back.locator(".steps input[type=checkbox]").nth(k).check()
    back.locator(".task-form input").last.fill("غيّرت السعر لـ 64.45"); back.locator(".task-form button:has-text('تم التسليم')").click()
    p.wait_for_selector(".task-section:has-text('سلّمتها ومستنية التأكيد') .item-card:has-text('N50011223A')")
    p.screenshot(path=f"{OUT}/47_work_mine.png", full_page=True)
    # the queue of my sections: take one
    q = p.locator(".task-section:has-text('طابور أقسامك')"); q.wait_for()
    q.locator(".item-card:has-text('N81000X') input[type=checkbox]").check(); q.locator(".bulk-bar button:has-text('خدهم')").click()
    p.wait_for_selector(".sec-tile:has-text('تعديل المحتوى')")
    # distribution and review (the admin supervises every section)
    p.click(".page-tabs button:has-text('التوزيع والمراجعة')"); p.wait_for_selector(".load-row .load-pill")
    rv = p.locator(".task-section:has-text('مستنية مراجعتك') .item-card:has-text('N81003X')"); rv.wait_for()
    rv.locator(".task-head").click(); rv.locator("button:has-text('اعتمد')").click()
    rv.locator(".stars button >> nth=3").click(); rv.locator(".task-form button:has-text('اعتمد')").click()
    p.wait_for_selector(".task-section:has-text('مستنية مراجعتك') .item-card:has-text('N81003X')", state="detached")
    p.click(".chips button:has-text('التوريد والتخزين')")
    qq = p.locator(".task-section:has-text('الطابور')").last; qq.locator(".item-card").first.wait_for()
    qq.locator(".bulk-bar input[type=checkbox]").check(); qq.locator(".bulk-bar button:has-text('وزّع بالتساوي')").click()
    wait_text(p, ".task-form", "هيتوزّعوا على اللي عنده أقل"); p.screenshot(path=f"{OUT}/48_work_distribute.png", full_page=True)
    p.click(".task-form button:has-text('وزّع')"); wait_text(p, "main", "اتوزّع")
    # the board
    p.click(".page-tabs button:has-text('المتابعة')"); p.wait_for_selector(".board-table tbody tr")
    assert p.locator(".board-table tbody tr").count() == 12
    wait_text(p, ".board-table thead", "فترة انتظار")
    # 0097: a long task waits for the sales, a bounced one says Noon did not change
    p.click(".page-tabs button:has-text('شغلي')"); p.wait_for_selector(".sec-tile")
    p.click(".sec-tile:has-text('تعديل المحتوى')")
    p.locator(".item-card:has-text('N81005X') .badge:has-text('نون ما اتغيّرش')").wait_for()
    wt = p.locator(".task-section:has-text('سلّمتها ومستنية التأكيد') .item-card:has-text('N81004X')"); wt.wait_for()
    assert "فترة انتظار" in wt.inner_text() and "القياس" in wt.inner_text()
    wt.locator(".task-head").click(); wt.locator(".task-body:has-text('بيع 1 قطعة على الأقل')").wait_for()
    # لوحتي: today, the month's KPI by part, past months
    p.click(".page-tabs button:has-text('لوحتي')"); p.wait_for_selector(".kpi-parts")
    assert p.locator(".kpi-part").count() == 5 and "مش مربوط بالمرتب" in p.inner_text("main")
    assert p.locator("table:has-text('الشهور اللي فاتت'), .task-section:has-text('الشهور اللي فاتت') tbody tr").count() >= 1
    p.screenshot(path=f"{OUT}/48b_my_board.png", full_page=True)
    # لوحة المدير: ranking, the weekly sample, owners, KPI settings
    p.click(".page-tabs button:has-text('لوحة المدير')"); p.wait_for_selector(".kpi-table tbody tr")
    assert p.locator(".kpi-table tbody tr.clickable").count() >= 3
    p.locator(".kpi-table tbody tr.clickable").first.click(); wait_text(p, ".kpi-table", "اتقفل بنجاح")
    p.screenshot(path=f"{OUT}/48c_manager_board.png", full_page=True)
    p.click(".chips button:has-text('الأقسام')"); wait_text(p, ".board-table", "المنتجات الراكدة")
    p.click(".chips button:has-text('العينة الأسبوعية')"); p.wait_for_selector(".audit-list .item-card")
    n0 = p.locator(".audit-list .item-card").count()
    p.locator(".audit-list .item-card").first.locator("button:has-text('سليم')").first.click()
    p.wait_for_function(f"document.querySelectorAll('.audit-list .item-card').length === {n0 - 1}")
    card = p.locator(".audit-list .item-card").first; card.locator("button:has-text('مش سليم')").click()
    assert card.locator("button:has-text('رجّعه للموظف')").is_disabled(), "a reason is required"
    card.locator(".task-form input").fill("الصور لسه بخلفية مش بيضا"); card.locator("button:has-text('رجّعه للموظف')").click()
    wait_text(p, "main", "مش سليم: الصور لسه بخلفية مش بيضا")
    p.click(".chips button:has-text('أصحاب المنتجات')"); p.fill("textarea", "N81010X N81011X")
    p.select_option("section.card select", "t-hus"); p.click("button:has-text('خليه صاحبهم')"); wait_text(p, "main", "اتحدّث 2 منتج")
    p.click(".chips button:has-text('إعدادات المؤشر')"); p.fill("label:has-text('الأثر') input", "30")
    wait_text(p, "main", "المجموع 105"); assert p.locator("button:has-text('احفظ')").is_disabled()
    p.fill("label:has-text('الجودة') input", "20"); p.click("button:has-text('احفظ')"); wait_text(p, "main", "اتحفظ")
    # rules: a threshold rule, try it, it shows as a sentence
    p.click(".page-tabs button:has-text('التوزيع الآلي')"); p.wait_for_selector(".rule-card")
    p.click("button:has-text('+ قاعدة جديدة')"); p.wait_for_selector(".rule-form")
    p.click(".rule-form button:has-text('احفظ القاعدة')"); wait_text(p, "main", "اكتب اسم القاعدة")
    p.fill(".rule-form label:has-text('اسم القاعدة') input", "تقسيم المحتوى")
    p.select_option(".rule-form label:has-text('القسم') select", label="تعديل المحتوى")
    p.select_option(".rule-form label:has-text('تروح لمين') select", "threshold")
    p.fill(".rule-form label:has-text('العدد') input", "100")
    p.select_option(".rule-form .targets >> nth=0 >> select", label="حسين شوقي")
    p.select_option(".rule-form .targets >> nth=1 >> select >> nth=0", label="عبدالله الوراقي")
    p.select_option(".rule-form .targets >> nth=1 >> select >> nth=1", label="Osama")
    p.screenshot(path=f"{OUT}/49_work_rule_form.png", full_page=True)
    p.click(".rule-form button:has-text('احفظ القاعدة')"); p.wait_for_selector(".rule-card:has-text('تقسيم المحتوى')")
    assert "لو أقل من 100: حسين شوقي، ولو 100 أو أكتر: عبدالله الوراقي (1) وOsama (1)" in p.inner_text(".rule-card:has-text('تقسيم المحتوى')")
    p.locator(".rule-card:has-text('تقسيم المحتوى') button:has-text('جرّب القاعدة')").click(); p.wait_for_selector(".dry-run")
    wait_text(p, ".dry-run", "تجربة بس")
    p.locator(".rule-card:has-text('تقسيم المحتوى') button[aria-label='لفوق']").click()
    p.wait_for_function("document.querySelector('.rule-card')?.innerText.includes('تقسيم المحتوى')")
    p.fill(".team-opts label:has-text('مهلة نون') input", "40"); p.click(".team-opts button:has-text('احفظ')"); wait_text(p, ".team-opts", "من 1 لـ 14")
    p.screenshot(path=f"{OUT}/50_work_rules.png", full_page=True)
    # reports by section and person
    p.click(".page-tabs button:has-text('التقارير')"); p.wait_for_selector(".work-reports table")
    wait_text(p, ".work-reports", "صح من أول مرة"); p.wait_for_selector(".week-bars .week-col")
    p.screenshot(path=f"{OUT}/51_work_reports.png", full_page=True)
    # settings → sections: supervisor, steps, auto-create
    p.goto(URL + "#/settings/team"); p.wait_for_selector(".section-card")
    assert p.locator(".section-card").count() == 12
    st = p.locator(".section-card:has-text('المنتجات الراكدة')"); st.locator(".section-card-head").click()
    st.locator("label:has-text('وزّع بنود القسم') input").check(); st.locator("label:has-text('طريقة التوزيع') select").select_option("even")
    st.locator("label:has-text('فترة الانتظار') input").fill("10"); st.locator("button:has-text('احفظ الدورة')").click(); wait_text(p, ".alert-ok", "اتحفظت")
    st.locator(".member-grid label:has-text('حسين شوقي') select").select_option("employee"); wait_text(p, ".alert-ok", "موظف")
    st.locator("input[aria-label='سعة حسين شوقي']").fill("15"); st.locator(".member-cap button:has-text('احفظ')").click(); wait_text(p, ".alert-ok", "حسين شوقي في")
    st.locator(".section-card-head").click()
    sc = p.locator(".section-card:has-text('رفض نون ومش Live')"); sc.locator(".section-card-head").click()
    sc.locator(".member-grid label:has-text('حسين شوقي') select").select_option("supervisor"); wait_text(p, ".alert-ok", "مشرف")
    sc.locator("label:has-text('يعمل بنوده لوحده') input").check(); sc.locator("button:has-text('احفظ القسم')").click()
    sc.locator(".badge:has-text('بيعمل بنوده لوحده')").wait_for()
    assert p.locator(".section-card:has-text('الإعلانات') label:has-text('يعمل بنوده لوحده')").count() == 0, "no auto-create for human sections"
    p.screenshot(path=f"{OUT}/52_settings_sections.png", full_page=True)
    # official holidays: read here, kept in HR (0096)
    hc = p.locator(".holidays-card"); hc.locator("text=عيد الميلاد").wait_for()
    assert hc.locator("text=شم النسيم").count() == 0, "past holidays hidden"
    assert hc.locator("a[href='#/hr/rules']").count() == 1, "points to HR"
    p.screenshot(path=f"{OUT}/53_settings_leaves.png", full_page=True)
    p.goto(URL + "#/team/tasks")
    # Team tasks (admin): today, send a task, work it, review, hold, product link
    p.goto(URL + "#/team/tasks?view=inbox"); p.wait_for_selector(".task-card")
    late_card = p.locator(".task-card:has-text('سحب وإعادة إضافة')")
    late_card.locator(".task-head").click()
    assert late_card.locator(".badge:has-text('متأخرة')").count() == 1, "30h-old task is late"
    late_card.locator("button:has-text('ابدأ')").click(); late_card.locator(".badge:has-text('شغال عليه')").wait_for()
    late_card.locator("button:has-text('انتظار')").click(); late_card.locator(".task-form button:has-text('حطها في الانتظار')").click()
    late_card.locator(".badge:has-text('انتظار: مستني المورد')").wait_for()
    assert late_card.locator(".badge:has-text('متأخرة')").count() == 0, "on hold is not late"
    late_card.locator("button:has-text('كمّل الشغل')").click(); late_card.locator("text=رجّعها للشغل بعد انتظار").wait_for()
    late_card.locator("input[aria-label='تعليق']").fill("خلصت نص الكمية"); late_card.locator("button:has-text('علّق')").click()
    late_card.locator(".ev-comment:has-text('خلصت نص الكمية')").wait_for()
    late_card.locator("input[type=checkbox] >> nth=0").click(); late_card.locator("tr.item-done").wait_for()
    late_card.locator("button:has-text('سلّم للمراجعة')").click()
    late_card.wait_for(state="detached")
    # the review waiting for me: return it with a reason, then approve
    p.goto(URL + "#/team/tasks?view=sent&st=review"); p.wait_for_selector(".task-card")
    rv = p.locator(".task-card:has-text('تحديث بيانات')"); rv.locator(".task-head").click()
    rv.locator("button:has-text('رجّعها للتعديل')").click()
    assert rv.locator(".task-form button:has-text('رجّعها للتعديل')").is_disabled(), "return needs a reason"
    rv.locator(".task-form textarea").fill("الصور ناقصة"); rv.locator(".task-form button:has-text('رجّعها للتعديل')").click()
    p.wait_for_selector(".task-card:has-text('تحديث بيانات')", state="detached")
    # approve with a rating: the task «تحديث بيانات» came back… use another review task from the sent list later
    p.screenshot(path=f"{OUT}/40_team_today.png", full_page=True)
    # send a new task: «المطلوب» is a dropdown you can type in; duplicates are refused; then it shows under «اللي بعته»
    p.click("button:has-text('+ مهمة عامة')"); p.wait_for_selector(".composer")
    assert p.locator(".composer button[type=submit]").is_disabled()
    p.select_option(".composer select", label="عبدالله الوراقي")
    p.click(".composer .combo input"); p.wait_for_selector(".combo-list")
    assert p.locator(".combo-list li").count() == 8, "all job types listed"
    p.fill(".composer .combo input", "تحد"); assert p.locator(".combo-list li").all_inner_texts() == ["تحديث بيانات"], "typing filters the list"
    p.fill(".composer .combo input", ""); p.click(".combo-list li:has-text('تخزين')")
    assert p.input_value(".composer .combo input") == "تخزين" and p.locator(".combo-list").count() == 0
    p.fill(".composer textarea >> nth=0", "N81001X | 5\nN81009X | 12 | 30 | وصل جديد")
    wait_text(p, ".composer", "2 منتج")
    p.click(".composer button[type=submit]"); wait_text(p, ".composer .alert-bad", "لسه مفتوحة")
    p.fill(".composer textarea >> nth=0", "N81009X | 12 | 30 | وصل جديد"); p.check(".composer .composer-urgent input")
    p.click(".composer .combo input"); p.screenshot(path=f"{OUT}/41_team_composer.png"); p.keyboard.press("Escape")
    p.click(".composer button[type=submit]"); p.wait_for_selector(".composer", state="detached")
    p.wait_for_selector(".page-tabs button[aria-selected=true]:has-text('مهام عامة')"); p.wait_for_selector(".seg button.on:has-text('اللي بعته')")
    sent = p.locator(".task-card:has-text('N81009X')"); sent.wait_for()
    assert sent.locator(".badge:has-text('عاجل')").count() == 1
    assert "منتج تجريبي رقم 10" in sent.inner_text(), "SKU matched to the catalog name"
    # schedule one for the next work morning (a job typed by hand): waits on my side, then «ابعتها دلوقتي»
    p.click("button:has-text('+ مهمة عامة')"); p.wait_for_selector(".composer")
    p.select_option(".composer select", label="حسين شوقي"); p.fill(".composer .combo input", "تصوير منتجات")
    p.fill(".composer textarea >> nth=0", "N81020X")
    p.click(".composer .pick:has-text('أول يوم شغل الصبح')"); wait_text(p, ".composer", "ولحد ساعتها مش هتظهر عنده")
    assert p.inner_text(".composer button[type=submit]") == "جدول المهمة"
    p.click(".composer .pick:has-text('ميعاد تختاره')"); p.fill(".composer input[type=datetime-local]", "2020-01-01T09:00")
    wait_text(p, ".composer", "اختار ميعاد جاي"); assert p.locator(".composer button[type=submit]").is_disabled()
    p.click(".composer .pick:has-text('أول يوم شغل الصبح')")
    p.screenshot(path=f"{OUT}/43_team_schedule.png")
    p.click(".composer button[type=submit]"); p.wait_for_selector(".composer", state="detached")
    p.wait_for_selector(".dot-chip.s-scheduled[aria-pressed=true]")
    sch = p.locator(".task-card:has-text('تصوير منتجات')"); sch.wait_for()
    assert sch.locator(".badge:has-text('مجدولة')").count() == 1 and "هتتبعت" in sch.inner_text()
    sch.locator("button:has-text('ابعتها دلوقتي')").click()   # the new task opens by itself
    p.click(".dot-chip.s-open"); sch.locator(".badge:has-text('جديد')").wait_for(); sch.locator("text=بعت المهمة المجدولة دلوقتي").wait_for()
    # the tasks page: views, status dots, search, filters, board, archive, export
    p.click(".seg button:has-text('الكل')"); p.wait_for_selector(".task-card")
    p.click(".dot-chip.s-done"); p.wait_for_timeout(150)
    assert p.locator(".task-card").count() >= 1 and all("خلص" in x for x in p.locator(".task-card .task-st").all_inner_texts())
    p.click(".dot-chip.s-open")
    p.click("button[aria-label='بحث بالـ SKU']"); p.fill(".pop-panel input[type=search]", "N81009X")
    p.wait_for_selector(".where li"); assert "عند عبدالله الوراقي" in p.inner_text(".where"), "where is this product now"
    assert p.locator(".task-card").count() == 1, "search filters the list"
    p.fill(".pop-panel input[type=search]", ""); p.click("button[aria-label='بحث بالـ SKU']")
    p.click("button[aria-label='الفلاتر']"); p.select_option(".filters-grid select >> nth=0", "تخزين"); p.wait_for_timeout(150)
    assert all("تخزين" in x for x in p.locator(".task-card .task-title strong").all_inner_texts())
    assert p.inner_text("button[aria-label='الفلاتر'] .ibadge") == "1"
    p.click(".filters-grid button:has-text('امسح الفلاتر')"); p.click("button[aria-label='الفلاتر']")
    with p.expect_download() as dl:
        p.click("button[aria-label='تصدير لإكسل']")
    assert dl.value.suggested_filename.startswith("team-tasks")
    p.click("button[aria-label='عرض أعمدة']"); p.wait_for_selector(".board")
    assert p.locator(".board-col").count() == 4 and p.locator(".dots").count() == 0
    p.screenshot(path=f"{OUT}/44_team_board.png", full_page=True)
    p.click("button[aria-label='عرض قائمة']")
    p.click(".seg button:has-text('الأرشيف')"); p.wait_for_selector(".task-card")
    assert "من أكتر من 30 يوم" in p.inner_text("main")
    # upload a Noon stock report → a «سحب وإعادة إضافة» task with those products
    import tempfile, os
    csv_path = os.path.join(tempfile.mkdtemp(), "noon-stock.csv")
    with open(csv_path, "w", encoding="utf-8") as fh:
        fh.write("partner_sku,sku,status,stock\nP1,N81040X,inactive,5\nP2,N81041X,live,9\nP3,N81042X,inactive,0\n")
    p.click(".seg button:has-text('الوارد')")
    p.click("button[aria-label='رفع تقرير المخزون من نون']"); p.set_input_files(".csv-panel input[type=file]", csv_path)
    wait_text(p, ".csv-panel", "3 صف")
    p.select_option(".csv-cols select >> nth=0", label="sku")
    p.click(".csv-values .chip:has-text('inactive')"); wait_text(p, ".csv-panel", "حط 2 منتج في مهمة")
    p.click(".csv-panel button:has-text('حط 2 منتج في مهمة')"); p.wait_for_selector(".composer")
    assert p.input_value(".composer .combo input") == "سحب وإعادة إضافة"
    assert p.input_value(".composer textarea >> nth=0").startswith("N81040X | 5 |  | inactive"), p.input_value(".composer textarea >> nth=0")
    p.click(".composer button[aria-label='اقفل']")
    # approve with a quality rating, then change it
    p.click(".page-tabs button:has-text('مهام عامة')"); p.click(".seg button:has-text('الكل')"); p.click(".dot-chip.s-review")
    rvw = p.locator(".task-card >> nth=0"); rvw.locator(".task-head").click()
    rvw.locator("button:has-text('اعتمد')").click(); rvw.locator(".stars button >> nth=3").click()
    wait_text(p, ".task-form", "كويس جدًا"); rvw.locator("button:has-text('اعتمد المهمة')").click()
    p.click(".dot-chip.s-done"); done1 = p.locator(".task-card:has(.badge:has-text('★★★★'))").first; done1.wait_for()
    done1.locator(".task-head").click(); done1.locator("button:has-text('غيّر التقييم')").click()
    done1.locator(".stars button >> nth=4").click(); done1.locator("button:has-text('احفظ التقييم')").click()
    done1.locator("text=قيّمها 5 من 5").wait_for()
    # manager view, reports, log
    p.click(".page-tabs button:has-text('المتابعة')"); p.wait_for_selector("text=حِمل كل واحد")
    assert p.locator("section.card:has-text('حِمل كل واحد') table tbody tr").count() == 3, "workers only (viewer excluded)"
    p.screenshot(path=f"{OUT}/42_team_manage.png", full_page=True)
    p.click(".page-tabs button:has-text('التقارير')"); p.wait_for_selector(".rep-stats")
    p.click(".rep-ctl .chip:has-text('آخر 30 يوم')"); p.wait_for_selector(".rep-chart svg rect")
    assert int(p.inner_text(".rep-stats .stat >> nth=0 >> .stat-value")) > 3, "done tasks in 30 days"
    assert p.locator(".rep-stats .kpi-delta").count() >= 1, "compared with the previous period"
    assert p.locator(".cap-card").count() == 3
    abd = p.locator(".cap-card:has-text('عبدالله الوراقي')"); assert abd.locator(".badge:has-text('قرب الحد')").count() == 1, "3 open of 3"
    abd.locator(".cap-edit").click(); abd.locator(".cap-input").fill("10"); abd.locator(".cap-input").press("Enter")
    abd.locator(".badge:has-text('متاح')").wait_for()
    p.hover(".rep-chart svg", position={"x": 500, "y": 80}); p.wait_for_selector(".rep-chart .lc-tip")
    p.screenshot(path=f"{OUT}/45_team_reports.png", full_page=True)
    with p.expect_download() as dl:
        p.click(".section-head button:has-text('أداء كل موظف')")
    assert dl.value.suggested_filename.startswith("team-performance")
    p.click(".page-tabs button:has-text('سجل النشاط')"); p.wait_for_selector(".timeline.log li")
    wait_text(p, ".timeline.log", "خلصت نص الكمية")
    p.select_option(".log-bar select >> nth=1", label="تعليقات"); p.wait_for_timeout(150)
    assert all(x for x in p.locator(".timeline.log li").all_inner_texts()) and p.locator(".timeline.log li").count() >= 1
    p.fill(".log-bar input[type=search]", "نص الكمية"); p.wait_for_timeout(150)
    assert p.locator(".timeline.log li").count() == 1
    p.screenshot(path=f"{OUT}/46_team_log.png")
    # product page lists the task and links to a prefilled composer
    p.goto(URL + "#/product/N81009X"); go_tab(p, "المهام"); p.wait_for_selector("text=تاريخ المنتج في مهام الفريق")
    p.wait_for_selector(".sku-tasks li:has-text('تخزين')")
    p.goto(URL + "#/product/N40292817A"); go_tab(p, "المهام"); p.wait_for_selector("text=تاريخ المنتج في مهام الفريق")
    p.wait_for_selector(".sku-tasks li:has-text('تعديل السعر')")
    p.click("button:has-text('ابعت لقسم')"); p.wait_for_selector(".send-team select"); p.click(".send-team button[aria-label='اقفل']")
    p.goto(URL + "#/product/N81009X"); go_tab(p, "المهام"); p.wait_for_selector("a[href='#/team/tasks?new=N81009X']")
    p.click("a:has-text('+ مهمة عامة')"); p.wait_for_function("location.hash.includes('team/tasks?new=N81009X')"); p.wait_for_selector(".composer:not(.send-team) textarea")
    assert p.input_value(".composer:not(.send-team) textarea >> nth=0").startswith("N81009X"), "composer prefilled with the SKU"
    p.click(".composer button[aria-label='اقفل']")
    # opened from an invitation email → choose a password first
    pi = page_with(b, {"mockInvite": "1"}); pi.wait_for_selector("text=أهلًا بيك")
    pi.screenshot(path=f"{OUT}/14_invite_welcome.png")
    # login page & pending
    pl = page_with(b, {"mockLoggedOut": "1"}); pl.wait_for_selector("text=تسجيل الدخول >> nth=0")
    pl.fill(".tag-card .field input >> nth=0", "a@b.com"); pl.fill("input[type=password]", "wrong-pass"); pl.click("button.btn-primary")
    pl.wait_for_selector(".alert-bad"); assert "غير صحيحة" in pl.inner_text(".alert-bad")
    pl.screenshot(path=f"{OUT}/11_login.png")
    pp = page_with(b, {"mockInactive": "1"}); pp.wait_for_selector("text=في انتظار التفعيل")
    pp.screenshot(path=f"{OUT}/12_pending.png")

    # ---- 2026-12-13: search on the product page, sorting by column, notifications above the page
    p.goto(URL + "#/"); p.goto(URL + "#/product/N60000002A"); p.wait_for_selector(".pjump input")
    first_name = p.inner_text("h1")
    p.fill(".pjump input", "N4029"); p.wait_for_selector(".pjump-item")
    target = p.locator(".pjump-item .pjump-meta span[dir=ltr]").first.inner_text()
    p.press(".pjump input", "Enter"); p.wait_for_function("t => location.hash.includes(t)", arg=target)
    p.wait_for_function("n => document.querySelector('h1') && document.querySelector('h1').innerText !== n", arg=first_name)
    assert p.input_value(".pjump input") == "", "box cleared after opening"
    p.goto(URL + "#/catalog"); p.wait_for_selector(".table tbody tr")
    p.click("th.th-sort:has-text('التكلفة النهائية') button"); p.wait_for_selector("th.th-sort.on[aria-sort=ascending]")
    def costs():
        vals = p.eval_on_selector_all(".table tbody tr", "rs => rs.map(r => r.cells[[...r.closest('table').tHead.rows[0].cells].findIndex(c => c.innerText.includes('التكلفة النهائية'))].innerText.split('\\n')[0])")
        return [float(v.replace(',', '')) for v in vals if v.strip() not in ('—', '')]
    p.wait_for_timeout(200); a = costs(); assert a == sorted(a), a
    p.click("th.th-sort:has-text('التكلفة النهائية') button"); p.wait_for_selector("th.th-sort.on[aria-sort=descending]")
    p.wait_for_timeout(200); d = costs(); assert d == sorted(d, reverse=True), d
    assert "تنازلي" in p.eval_on_selector("select[aria-label='الترتيب']", "s => s.options[s.selectedIndex].text")
    p.goto(URL + "#/review?pinned"); p.wait_for_selector("table.pinned-table th[data-sortable]")
    th = p.locator("table.pinned-table th[data-sortable]").first
    th.click(); p.wait_for_selector("table.table th[data-dir=asc]"); th.click(); p.wait_for_selector("table.table th[data-dir=desc]")
    p.evaluate("sessionStorage.clear()"); p.goto(URL + "#/"); p.goto(URL + "#/catalog"); p.wait_for_selector(".table tbody tr"); p.wait_for_timeout(300)
    p.click(".bell-btn"); p.wait_for_selector(".bell-panel li")
    top = p.evaluate("""() => { const r = document.querySelector('.bell-panel').getBoundingClientRect();
      const th = document.querySelector('.table thead th').getBoundingClientRect();
      const pts = [[r.left + 20, th.top + th.height / 2], [r.left + 20, Math.min(r.bottom - 10, innerHeight - 5)]];
      return pts.every(([x, y]) => !!document.elementFromPoint(x, y).closest('.bell-panel')) }""")
    assert top, "notifications panel is drawn above the page"
    p.screenshot(path=f"{OUT}/13_bell_on_top.png"); p.keyboard.press("Escape")

    # ---- 2026-12-14: net profit (managers)
    p.goto(URL + "#/"); p.goto(URL + "#/profit"); p.wait_for_selector(".np-wf-bar.net")
    assert p.locator(".np-wf-col").count() == 6 and p.locator(".np-chart .np-b.est").count() > 0, "sales, 4 costs, net"
    assert p.locator(".np-card-net").count() == 1 and p.locator(".np-ins li").count() >= 2, "net card + insights"
    p.click(".np-ledger-wrap summary"); p.wait_for_selector(".np-ledger .np-total")
    p.click(".np-periods button:has-text('7 أيام')"); p.wait_for_function("document.querySelectorAll('.np-chart g').length === 7")
    p.click(".np-products-head button:has-text('تصنيفات')"); p.wait_for_selector(".np-table tbody tr")
    assert p.locator(".np-table tbody tr").count() == 5, "5 categories"
    p.click(".chips button:has-text('بيخسر')")
    p.screenshot(path=f"{OUT}/14_net_profit.png")

    # ---- 2026-12-14: the Noon price read from Noon (time shown)
    p.goto(URL + "#/"); p.goto(URL + "#/product/N40292817B"); wait_text(p, "main", "السعر النهائي من نون")

    # ---- 2026-12-14: «العروض»
    p.goto(URL + "#/"); p.goto(URL + "#/profit/offers"); p.wait_for_selector(".offers-table tbody tr")
    assert p.locator(".offers-table tbody tr").count() == 2, "two running"
    p.click(".offers .chips button:has-text('بتخسر')"); p.wait_for_function("document.querySelectorAll('.offers-table tbody tr').length === 1")
    p.click(".offers .chips button:has-text('خلصت')"); wait_text(p, ".offers-table", "التقرير لسه شايله")
    p.screenshot(path=f"{OUT}/15_offers.png")

    # ---- 2026-12-15: the price breakdown is folded until clicked
    p.goto(URL + "#/"); p.goto(URL + "#/product/N40292817B"); p.wait_for_selector(".breakdown-wrap summary")
    assert not p.locator(".breakdown-wrap .breakdown").first.is_visible(), "folded at first"
    p.locator(".breakdown-wrap summary").first.click(); p.wait_for_selector(".breakdown-wrap[open] .breakdown")
    p.locator(".breakdown-wrap").first.screenshot(path=f"{OUT}/16_breakdown_open.png")

    # ---- 2026-12-15: product page top — header with codes/chips/actions, 5 number cards, sticky bar
    p.goto(URL + "#/"); p.goto(URL + "#/product/N40292817B"); p.wait_for_selector(".kpis .kpi-hero")
    assert p.locator(".kpis .kpi").count() == 5 and p.locator(".ph-codes .code-chip").count() >= 2
    assert p.locator(".ph-actions button:has-text('تحديث من نون')").count() == 1 and p.locator(".card.product-sync").count() == 0, "big sync cards gone"
    p.screenshot(path=f"{OUT}/17_product_top.png")
    p.mouse.wheel(0, 1400); p.wait_for_selector(".topbar .prod-sticky.show"); p.screenshot(path=f"{OUT}/18_product_sticky.png")

    # ---- 2026-12-15: decision bar under the number cards
    p.goto(URL + "#/"); p.goto(URL + "#/product/N40292817B"); p.wait_for_selector(".verdict-bar .vb-head")
    p.locator(".verdict-bar").screenshot(path=f"{OUT}/19_verdict.png")
    if p.locator(".verdict-bar button:has-text('جرّب السعر المقترح')").count():
        p.click(".verdict-bar button:has-text('جرّب السعر المقترح')"); p.wait_for_function("[...document.querySelectorAll('#try-price input')].some(i => i.value)")

    # ---- 2026-12-16: redesign — sidebar counts, top bar search, catalog cards/pictures/bulk, reports counts, check → try price
    p.goto(URL + "#/catalog"); p.wait_for_selector(".table tbody tr")
    p.wait_for_selector(".sidebar .nav-item:has-text('فحص المنتجات') .nav-count.bad"); p.click(".tb-user .tb-av"); wait_text(p, ".tb-menu", "تسجيل الخروج"); p.keyboard.press("Escape")
    assert p.locator(".tb-search").count() == 0, "the page's own search is on screen → no second box"
    p.mouse.wheel(0, 900); p.wait_for_selector(".tb-search"); assert p.locator(".tb-sync").count() == 0, "sync hides on scroll"
    p.evaluate("window.scrollTo(0, 0)")
    p.wait_for_selector(".cat-main .chip-count"); p.wait_for_selector(".cat-prod .thumb img")
    p.locator(".cat-ck input").nth(1).check(); p.locator(".cat-ck input").nth(2).check(); wait_text(p, ".cat-bulk", "2 محدد")
    with p.expect_download() as dl: p.click(".cat-bulk button:has-text('صدّر المحدد')")
    assert dl.value.suggested_filename.startswith("noon-catalog-selected")
    p.click(".cat-view button:has-text('كروت')"); p.wait_for_selector(".cat-card"); p.reload(); p.wait_for_selector(".cat-card")   # remembered
    p.locator(".cat-card").first.click(); p.wait_for_selector(".prod-head"); p.goto(URL + "#/catalog"); p.click(".cat-view button:has-text('جدول')")
    p.keyboard.press("Control+k"); p.keyboard.type("N40292817B"); p.wait_for_selector(".tb-item:has-text('N40292817B')"); p.keyboard.press("Enter")
    wait_text(p, ".prod-head", "N40292817B")
    assert p.locator(".tb-search").count() == 0, "product page: its own search box shows, the top one hides"
    p.keyboard.press("Control+k"); p.wait_for_selector(".tb-search input:focus"); p.keyboard.type("التقارير"); p.wait_for_selector(".tb-item:has-text('التقارير')"); p.keyboard.press("Enter")
    p.wait_for_selector(".xp-card"); p.wait_for_function("[...document.querySelectorAll('.xp-count')].filter(c => /\\d/.test(c.innerText)).length >= 8")
    p.screenshot(path=f"{OUT}/60_reports.png", full_page=True)
    p.goto(URL + "#/check"); p.wait_for_selector(".pc-try"); sku = p.locator(".pc-table tbody tr:has(.pc-try) .pc-prod small").first.inner_text()
    p.locator(".pc-try").first.click(); p.wait_for_function("[...document.querySelectorAll('#try-price input')].some(i => i.value)")
    assert sku.split(' ')[0] in p.url, (sku, p.url)
    # 0078: Noon problems — product header chip → Noon tab → a problem opens why / Noon's words / what to do; the problems page
    p.goto(URL + "#/product/N40292817B"); p.wait_for_selector(".chip-btn"); p.click(".chip-btn"); p.wait_for_selector(".np-card .np-chip")
    p.locator(".np-card .np-chip").first.click(); wait_text(p, ".np-detail", "المقترح")
    wait_text(p, ".kpi", "حملة أو خصم نون")
    p.goto(URL + "#/noon-tools/problems"); p.wait_for_selector(".npp-kinds button")
    n_all = p.locator(".npp-table tbody tr").count(); p.locator(".npp-kinds button").nth(1).click()
    assert p.locator(".npp-table tbody tr").count() < n_all, "a kind card filters"
    p.locator(".npp-table .np-chip").first.click(); wait_text(p, ".npp-table .np-detail", "المقترح")
    p.screenshot(path=f"{OUT}/62_noon_problems.png", full_page=True)
    p.goto(URL + "#/review"); p.wait_for_selector("tr.rv-row"); p.locator("tr.rv-row").first.click(); p.wait_for_selector(".rv-cand")
    p.screenshot(path=f"{OUT}/61_review.png", full_page=True)
    p.on("dialog", lambda d: d.accept()); p.locator(".rv-cand .rv-approve").first.click(); wait_text(p, ".alert", "اتعتمدت تكلفة")
    # the product page: the period's Noon fees, the net and the returns beside the revenue (0123)
    p.goto(URL + "#/product/N40292817A"); go_tab(p, "نون"); p.wait_for_selector(".range-sum")
    wait_text(p, ".range-sum", "عمولة ورسوم نون"); wait_text(p, ".range-sum", "صافي الربح"); wait_text(p, ".range-sum", "مرتجع 2")
    p.screenshot(path=f"{OUT}/63_product_money.png")
    # any page: filter, scroll down, open a product, come back → the same filter and the same place
    pk = page_with(b, {}, h=600); pk.goto(URL + "#/noon-tools/restock"); pk.wait_for_selector("table tbody tr")
    pk.click(".chips button:has-text('خلص مخزونها')"); pk.wait_for_timeout(200)
    n_out = pk.locator("table tbody tr").count()
    pk.evaluate("window.scrollTo(0, 250)"); pk.wait_for_timeout(300)
    y0 = pk.evaluate("window.scrollY"); assert y0 > 50, f"page tall enough to scroll ({y0})"
    pk.evaluate("location.hash = '#/product/N40292817A'"); pk.wait_for_selector(".prod-head")
    assert pk.evaluate("window.scrollY") < 5, "a new page starts at the top"
    pk.go_back(); pk.wait_for_selector("table tbody tr")
    pk.wait_for_function(f"Math.abs(window.scrollY - {y0}) < 6", timeout=5000)
    assert pk.locator(".chips button.active:has-text('خلص مخزونها'), .chips button[aria-pressed=true]:has-text('خلص مخزونها'), .chips button.on:has-text('خلص مخزونها')").count() == 1 \
        or pk.locator("table tbody tr").count() == n_out, "the filter is kept"
    assert pk.locator("table tbody tr").count() == n_out, "same rows after coming back"
    pk.screenshot(path=f"{OUT}/64_back_keeps_place.png")
    # the floating pricing calculator: opens over the page, by hand or from a SKU / barcode
    url_before = pk.url
    pk.click(".pcalc-fab"); pk.wait_for_selector(".pcalc")
    pk.fill(".pcalc-fields label:has-text('سعر القطعة') input", "50")
    wait_text(pk, ".pcalc-box.main", "ر.س")
    pk.fill(".pcalc-fields label:has-text('سعر البيع') input", "60")
    wait_text(pk, ".pcalc-at", "بيخسر")
    pk.fill(".pcalc-fields label:has-text('سعر البيع') input", "200")
    wait_text(pk, ".pcalc-at", "يحقق الهدف")
    # pieces and the supplier's discount: 50 × 2 − 10% = 90 for the code
    pk.fill(".pcalc-fields label:has-text('عدد القطع') input", "2")
    pk.fill(".pcalc-disc input", "10")
    wait_text(pk, ".pcalc-fc", "90.00")
    pk.fill(".pcalc-fields label:has-text('عدد القطع') input", "1"); pk.fill(".pcalc-disc input", "")
    t_health = pk.inner_text(".pcalc-box.main")
    pk.select_option(".pcalc-pick label:has-text('الفئة') select", index=1)          # a category on Noon's normal fees
    wait_text(pk, ".pcalc-pick", "رسوم نون العادية")
    assert pk.locator(".pcalc-pick label:has-text('حجم الشحنة')").count() == 1, "the size shows for Noon's normal fees"
    pk.wait_for_function("t => document.querySelector('.pcalc-box.main').innerText !== t", arg=t_health, timeout=3000)
    pk.select_option(".pcalc-pick label:has-text('الفئة') select", "health")
    pk.fill(".pcalc-code input", "6281000000011"); pk.click(".pcalc-code button")
    wait_text(pk, ".pcalc-prod", "N40292817")
    assert pk.url == url_before, "the page stays as it is"
    pk.screenshot(path=f"{OUT}/65_price_calc.png")
    pk.keyboard.press("Escape"); pk.wait_for_timeout(200)
    assert pk.locator(".pcalc").count() == 0, "Esc closes it"
    # the lists' search boxes find products by barcode too (the barcode of N40292817A/B)
    pk.goto(URL + "#/noon-tools/problems"); pk.wait_for_selector(".npp-table tbody tr")
    pk.fill("input.npp-q", "6281000000011")
    pk.wait_for_function("(() => { const r = [...document.querySelectorAll('.npp-table tbody tr')].filter(x => /N\\d{8}[A-Z]/.test(x.innerText)); return r.length > 0 && r.every(x => /N40292817[AB]/.test(x.innerText)) })()", timeout=5000)
    pk.fill("input.npp-q", "9999999999999"); pk.wait_for_timeout(600)
    assert pk.locator(".npp-table tbody tr:has-text('N40292817')").count() == 0, "an unknown barcode finds nothing"
    b.close()
srv.shutdown()
real = [e for e in errors if "ERR_FAILED" not in e]  # blocked web-font requests
assert not real, real
print("screenshots:", OUT)
print("ALL UI CHECKS PASSED")
