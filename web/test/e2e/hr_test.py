"""HR screens in a browser, against the real database (started by run_hr.sh).

Checks the numbers HR acts on (payroll of the last period, attendance statuses, the home counters),
what an ordinary employee can and cannot see, and the request → approval → payroll approval flow.
"""
import datetime, os, subprocess, sys
from playwright.sync_api import sync_playwright

URL = "http://127.0.0.1:4180/"
DB = os.environ["E2E_DB"]
CHROME = os.environ.get("CHROME")
HR_TABS = ["", "attendance", "requests", "employees", "payroll", "leave-year", "reports", "forms", "shifts", "rules", "devices", "audit"]
ME_TABS = ["me", "my-attendance", "request", "my-pay", "app"]
failures, passed = [], []


def sql(q):
    return subprocess.run(["psql", "-X", "-At", "-d", DB, "-c", q], check=True, capture_output=True, text=True).stdout.strip()


def check(name, ok, detail=""):
    (passed if ok else failures).append(name if ok else f"{name}: {detail}")
    print(("ok   " if ok else "FAIL ") + name + ("" if ok else f" — {detail}"))


today, prev_from, prev_to, absent1, late_day = sql(
    "select today, prev_from, prev_to, absent1, late_day from e2e.expect").split("|")
is_friday = datetime.date.fromisoformat(today).weekday() == 4


def login(browser, email):
    ctx = browser.new_context(viewport={"width": 1440, "height": 900}, locale="ar-EG")
    p = ctx.new_page(); p.errs = []
    p.on("pageerror", lambda e: p.errs.append(f"pageerror: {e}"))
    p.on("response", lambda r: "/rest/v1/" in r.url and r.status >= 400 and p.errs.append(f"api {r.status} {r.url.split('/rest/v1/')[1][:100]}"))
    p.goto(URL); p.wait_for_selector("input[type=password]")
    p.locator("input").first.fill(email); p.locator("input[type=password]").fill("secret123")
    p.locator(".tag-go").first.click()
    p.wait_for_selector("nav a, .sidebar a, aside a", timeout=20000)
    return p


def open_hr(p, route):
    p.errs.clear()
    p.goto(URL + "#/hr" + (f"/{route}" if route else "")); p.reload()   # a fresh load, so the page reads what the other user just did
    p.wait_for_selector(".hr-app")
    p.wait_for_function("!document.querySelector('.hr-app .loading')", timeout=15000)
    p.wait_for_timeout(400)


def page_ok(p, name):
    errs = [e for e in p.errs] + [f"error box: {t[:150]}" for t in p.locator(".hr-app .err").all_inner_texts()]
    check(f"{name} opens without errors", not errs, "; ".join(errs[:3]))


def row_cells(p, name):
    """The cells of the table row whose header is this employee's name, keyed by column title."""
    heads = [h.strip() for h in p.locator("table.t thead th").all_inner_texts()]
    row = p.locator("table.t tbody tr", has=p.locator(f"th:text-is('{name}')")).first
    cells = [name] + [c.strip() for c in row.locator("td").all_inner_texts()]
    return dict(zip(heads, cells))


with sync_playwright() as pw:
    b = pw.chromium.launch(**({"executable_path": CHROME} if CHROME else {}), args=["--no-sandbox"])

    # ---------- HR manager ----------
    hr = login(b, "admin@test")
    for t in HR_TABS:
        open_hr(hr, t); page_ok(hr, f"HR «{t or 'home'}»")

    open_hr(hr, "")
    stats = dict(zip(hr.locator(".stats .stat .muted").all_inner_texts(), hr.locator(".stats .stat .v").all_inner_texts()))
    if is_friday:
        check("home: no «مش على البصمة» counter on a day off", "مش على البصمة" not in stats, str(stats))
    else:
        check("home: كريم and the admin counted «مش على البصمة», nobody absent", stats.get("مش على البصمة") == "2" and stats.get("غايب") == "0", str(stats))
    check("home: 5 employees (4 + the admin's account)", "من 5" in stats.get("حاضر", ""), str(stats))
    if not is_friday:
        check("home: the 3 who punched today are present", stats.get("حاضر", "").startswith("3 "), str(stats))

    open_hr(hr, "payroll")
    hr.click("button[aria-label='الفترة اللي قبلها']"); hr.wait_for_timeout(500)
    expect = {"أحمد": ("6,000", "—", "—", "—"), "بسمة": ("5,600", "200", "—", "200"),
              "منى": ("6,000", "—", "—", "—"), "كريم": ("6,000", "—", "—", "—")}
    for name, (net, absence, late, pen) in expect.items():
        c = row_cells(hr, name)
        got = (c.get("الصافي"), c.get("خصم غياب", "").lstrip("-"), c.get("خصم تأخير وانصراف", "").lstrip("-"), c.get("جزاءات", "").lstrip("-"))
        check(f"payroll last period: {name}", got == (net, absence, late, pen), f"expected {(net, absence, late, pen)}, got {got}")
    c = row_cells(hr, "هاني")
    check("payroll: هاني (gone after one day) stops at 0, never negative", c.get("الصافي") == "—" and c.get("خصم غياب", "—") != "—", str(c))
    warn = " ".join(hr.locator(".err").all_inner_texts())
    check("payroll: says what could not be deducted from هاني", "هاني" in warn and "وقف عند صفر" in warn, warn[:200])
    check("payroll: says هاني's installment will be deferred", "هيتأجل لوحده" in warn, warn[:300])

    open_hr(hr, f"attendance?d={absent1}")
    check("attendance: بسمة absent on her missing day", "غياب" in row_cells(hr, "بسمة").get("الحالة", ""), str(row_cells(hr, "بسمة")))
    check("attendance: كريم «مش على البصمة», not absent", row_cells(hr, "كريم").get("الحالة") == "مش على البصمة", str(row_cells(hr, "كريم")))
    check("attendance: أحمد present", row_cells(hr, "أحمد").get("الحالة") == "حاضر", str(row_cells(hr, "أحمد")))
    open_hr(hr, f"attendance?d={late_day}")
    check("attendance: منى late 90 min", "متأخر 90" in row_cells(hr, "منى").get("الحالة", ""), str(row_cells(hr, "منى")))

    kid = sql("select id from public.hr_employees where code = '104'")
    open_hr(hr, f"employee/{kid}"); page_ok(hr, "employee page (كريم)")

    # ---------- the employee himself ----------
    emp = login(b, "emp@test")
    for t in ME_TABS:
        open_hr(emp, t); page_ok(emp, f"employee «{t}»")
    tabs = emp.locator(".hr-tabs a").all_inner_texts()
    check("employee sees only his own tabs", not any(x in tabs for x in ["المرتبات", "الموظفين", "الحضور"]), str(tabs))
    open_hr(emp, "payroll")
    check("employee cannot open payroll", "الصافي" not in emp.locator("table").all_inner_texts().__str__() and "بسمة" not in emp.inner_text("body"), "payroll table visible")
    # straight to the API with his own login: the database must hide everyone else
    seen = emp.evaluate("""async () => {
      const k = Object.keys(localStorage).find((x) => x.startsWith('sb-') && x.endsWith('-auth-token'));
      const h = { apikey: 'e2e-anon', Authorization: 'Bearer ' + JSON.parse(localStorage[k]).access_token };
      const get = async (q) => (await fetch('/rest/v1/' + q, { headers: h })).json();
      return { punches: [...new Set((await get('hr_punches?select=device_user_id')).map((r) => r.device_user_id))],
               employees: (await get('hr_employees?select=full_name')).map((r) => r.full_name),
               payroll: await get('hr_payroll_runs?select=period_key') };
    }""")
    check("employee's API reads: own punches only", seen["punches"] == ["101"], str(seen["punches"]))
    check("employee's API reads: own employee record only", seen["employees"] == ["أحمد"], str(seen["employees"]))
    check("employee's API reads: no payroll runs", seen["payroll"] == [], str(seen["payroll"]))

    # request → HR approves
    start = (datetime.date.fromisoformat(today) + datetime.timedelta(days=10)).isoformat()
    open_hr(emp, "request")
    emp.locator("label.f:has-text('من يوم') input").fill(start)
    emp.locator("label.f:has-text('لحد يوم') input").fill(start)
    emp.locator("label.f:has-text('السبب') textarea").fill("اختبار e2e")
    emp.click("button:has-text('ابعت الطلب للمدير')")
    emp.wait_for_function("location.hash.includes('/hr/me')", timeout=10000)
    check("employee request saved", sql(f"select status from public.hr_requests where reason = 'اختبار e2e'") == "pending")

    open_hr(hr, "requests")
    card = hr.locator("div.stack", has=hr.locator("text=«اختبار e2e»")).last
    card.locator("button:has-text('وافق')").first.click(); hr.wait_for_timeout(1500)
    check("HR approves the request", sql("select status from public.hr_requests where reason = 'اختبار e2e'") == "approved")

    # approve the last period → the employee sees his approved slip
    open_hr(hr, "payroll")
    hr.click("button[aria-label='الفترة اللي قبلها']"); hr.wait_for_timeout(500)
    hr.on("dialog", lambda d: d.accept())
    hr.click("button:has-text('اعتمد الشهر واقفله')"); hr.wait_for_selector("text=معتمد ومقفول", timeout=10000)
    check("payroll approved and stored", sql("select count(*) from public.hr_payroll_runs where status = 'approved'") == "1")
    check("approval records what هاني's loan really got (0 of 1000)",
          sql("select (paid->>'%s')::numeric = 0 and paid - '%s' = '{}' from public.hr_loans" % (prev_to[:7], prev_to[:7])) == "t",
          sql("select paid::text from public.hr_loans"))
    hid = sql("select id from public.hr_employees where code = '105'")
    open_hr(hr, f"employee/{hid}")
    hr.click("button:has-text('السُلف')"); hr.wait_for_timeout(500)
    body = hr.inner_text("body")
    check("employee page: the loan shows the deferred installment", "اتأجل 1,000 لآخر السلفة" in body and "فاضل 2,000" in body, body[-400:])
    open_hr(emp, "my-pay")
    check("employee sees the approved slip", emp.locator(".chip:has-text('معتمد')").count() == 1 and "6,000" in emp.inner_text("body"))

    # ---------- 0119: half day, holidays, Ramadan, dated shifts, last year's balance ----------
    def shot(p, name, full=True):
        if os.environ.get("SHOTS"): p.screenshot(path=f"{os.environ['SHOTS']}/{name}.png", full_page=full)
    t0 = datetime.date.fromisoformat(today); year = t0.year
    work = t0 + datetime.timedelta(days=11 if (t0 + datetime.timedelta(days=11)).weekday() != 4 else 12)
    open_hr(emp, "request")
    emp.click("button.pill:has-text('إذن نص يوم')")
    emp.locator("label.f:has-text('اليوم') input").first.fill(work.isoformat()); emp.wait_for_timeout(300)
    check("half day: costs half a day", "0.5 يوم" in emp.locator(".impact").inner_text(), emp.locator(".impact").inner_text())
    shot(emp, "half")
    emp.click("button:has-text('ابعت الطلب للمدير')"); emp.wait_for_function("location.hash.includes('/hr/me')", timeout=10000)
    check("half day saved", sql("select half from public.hr_requests where type = 'half'") == "second")
    open_hr(hr, "requests")
    check("half day: no «as exception» button", hr.locator("button:has-text('وافق كاستثناء')").count() == 0)

    # permissions: whole hours, 4 a month
    day0 = t0 if t0.weekday() != 4 else t0 + datetime.timedelta(days=1)
    sql(f"insert into public.hr_requests (employee_id, type, start_date, end_date, minutes, status) select id, 'early', '{day0}', '{day0}', 120, 'pending' from public.hr_employees where code = '101'")
    open_hr(emp, "request"); emp.click("button.pill:has-text('إذن انصراف بدري')")
    emp.locator("label.f:has-text('اليوم') input").fill(day0.isoformat()); emp.wait_for_timeout(300)
    body = emp.locator(".form-page").inner_text()
    check("permission: one hour is the least, leaves at 4", "ساعة" in body and "4:00 م" in body and "2 من 4" in body, body); shot(emp, "perm")
    sql(f"update public.hr_requests set minutes = 240 where type = 'early'"); open_hr(emp, "request"); emp.click("button.pill:has-text('إذن انصراف بدري')")
    emp.locator("label.f:has-text('اليوم') input").fill(day0.isoformat()); emp.wait_for_timeout(300)
    check("permission: nothing left, warned but can still ask", "زيادة هتتحسب انصراف بدري" in emp.locator(".form-page").inner_text() and emp.locator("button:has-text('ابعت الطلب للمدير')").is_enabled(), emp.locator(".form-page").inner_text())
    sql("delete from public.hr_requests where type = 'early'")

    open_hr(hr, "rules")
    card = hr.locator(".card", has=hr.locator("h2:text-is('الإجازات الرسمية')"))
    card.locator(f"button.pill:text-is('{year + 1}')").click()
    card.locator("button:has-text('ضيف الإجازات الثابتة')").click(); hr.wait_for_timeout(1200)
    check("holidays: next year's fixed ones added", sql(f"select count(*) from public.hr_holidays where day >= '{year + 1}-01-01'") == "7")
    card.locator("input[aria-label='محسوبة: عيد العمال']").click(); hr.wait_for_timeout(1200)
    check("holidays: not counted, still listed", sql("select name from public.hr_holidays_skipped") == "عيد العمال" and card.locator("text=عيد العمال").count() == 1)
    card.locator("input[aria-label='اتاخدت يوم: عيد الشرطة وثورة 25 يناير']").fill(f"{year + 1}-01-28"); hr.wait_for_timeout(1200)
    check("holidays: taken on another day", sql(f"select official_day from public.hr_holidays where day = '{year + 1}-01-28'") == f"{year + 1}-01-25")
    s2 = hr.locator(".card", has=hr.locator("h2:has-text('مواعيد رمضان')"))
    s2.locator("button:has-text('+ ضيف مواعيد')").click()
    s2.locator("label.f:has-text('من يوم') input").fill(today); s2.locator("label.f:has-text('لحد يوم') input").fill((t0 + datetime.timedelta(days=2)).isoformat())
    s2.locator("button:has-text('احفظ المواعيد')").click(); hr.wait_for_timeout(1200)
    check("season hours saved", sql("select hours->0->>'start' from public.hr_season_hours") == "10:00")
    page_ok(hr, "rules after the edits"); shot(hr, "rules")
    open_hr(emp, "me"); check("the employee sees the season hours", "رمضان" in emp.inner_text("body") and "10:00" in emp.inner_text("body")); shot(emp, "me")
    sql("delete from public.hr_season_hours")

    # a new schedule from a day: the days before it keep the old one
    aid = sql("select id from public.hr_employees where code = '101'")
    open_hr(hr, f"employee/{aid}"); hr.click("button:has-text('تعديل البيانات')")
    m = hr.locator(".modal"); m.locator("label.f:has-text('بيبدأ') input").fill("11:00"); m.locator("label.f:has-text('بيخلص') input").fill("19:00")
    m.locator("text=المواعيد الجديدة من يوم").wait_for(); shot(hr, "sched_form", False)
    m.locator("button:text-is('احفظ')").click(); hr.wait_for_timeout(1500)
    check("dated schedule: old hours kept until yesterday, new from today",
          sql(f"select (select start_time from app_private.hr_schedule('{aid}', '{today}'::date - 1)) || '|' || (select start_time from app_private.hr_schedule('{aid}', '{today}'))") == "09:00:00|11:00:00")
    hr.click(".tabs button:has-text('المواعيد')"); hr.wait_for_timeout(300)
    check("dated schedule: listed on his page", "قديمة" in hr.inner_text("body")); page_ok(hr, "employee page after"); shot(hr, "sched_tab", False)
    open_hr(hr, "employees")
    hr.locator("input[aria-label='اختار أحمد']").check(); hr.click("button:has-text('حدد مواعيد')"); hr.click("button.pill:has-text('ورديات متغيرة')"); hr.wait_for_timeout(200); shot(hr, "rotate", False)
    hr.click("button[aria-label='قفل']")

    # a day's box: he worked the holiday and takes this day instead
    sql(f"insert into public.hr_holidays (day, official_day, name) values ('{absent1}'::date - 1, '{absent1}'::date - 1, 'إجازة الاختبار') on conflict do nothing")
    bid = sql("select id from public.hr_employees where code = '102'")
    open_hr(hr, f"employee/{bid}"); hr.click("button[aria-label='الفترة اللي قبلها']"); hr.wait_for_timeout(500)
    d = datetime.date.fromisoformat(absent1)
    hr.locator("table.t tbody tr", has=hr.locator("td:has-text('غياب'), .chip:has-text('غياب')")).last.click(); hr.wait_for_timeout(300)
    shot(hr, "day", False)
    hr.click("button:has-text('أيوه، بدلها')"); hr.wait_for_timeout(1500)
    check("holiday swap saved for one employee", sql("select (taken_on - holiday_day)::text from public.hr_holiday_swaps") == "1", sql("select * from public.hr_holiday_swaps"))
    check("holiday swap: his absence is now a holiday", "بدل إجازة الاختبار" in hr.inner_text("body"), hr.locator("table.t").last.inner_text()[:600])
    sql("delete from public.hr_holiday_swaps; delete from public.hr_holidays")

    # last year's balance: cash, then undo
    open_hr(hr, "leave-year"); hr.click(f"button.pill:text-is('{year - 1}')"); hr.wait_for_selector("button:text-is('اعتمد')", timeout=15000)
    row = hr.locator("table.t tbody tr", has=hr.locator("th a:text-is('أحمد')"))
    row.locator("button:text-is('فلوس')").click(); hr.wait_for_timeout(300)
    row.locator("label:has-text('بفلوس') input").fill("14"); hr.wait_for_timeout(300)
    check("leave balance: 14 days = one month's pay", row.locator("input[aria-label='المبلغ']").input_value() == "6000", row.locator("input[aria-label='المبلغ']").input_value())
    row.locator("label:has-text('يترحّل') input").fill("7"); shot(hr, "leave_year", False)
    row.locator("button:text-is('اعتمد')").click(); hr.wait_for_timeout(3000)
    check("leave balance: 6000 goes with the pay, 7 days carried", sql(f"select a.amount || '|' || y.carry_days from public.hr_leave_years y join public.hr_adjustments a on a.id = y.adjustment_id") == "6000|7")
    check("leave balance: shown as approved", "اترحّل 7 يوم" in row.inner_text(), row.inner_text())
    row.locator("button:has-text('إلغاء')").click(); hr.wait_for_timeout(2500)
    check("leave balance: undone", sql("select count(*) from public.hr_adjustments") == "0" and sql("select count(*) from public.hr_leave_years") == "0")
    page_ok(hr, "leave-year after")

    # January: the employee's card
    emp.clock.set_fixed_time(datetime.datetime(year + 1, 1, 5, 9, 0)); open_hr(emp, "me")
    try: emp.wait_for_selector("text=رحّلهم", timeout=15000)
    except Exception: pass
    check("January: he is asked «carry or cash»", "رحّلهم" in emp.inner_text("body") and f"من {year}" in emp.inner_text("body"), emp.inner_text("body")[:500]); shot(emp, "january")
    hr.clock.set_fixed_time(datetime.datetime(year + 1, 1, 5, 9, 0)); open_hr(hr, "")
    try: hr.wait_for_selector("text=لسه ماتقفلش", timeout=15000); told = True   # the home page counts everyone's year first
    except Exception: told = False
    check("January: HR is reminded", told); open_hr(hr, "leave-year"); page_ok(hr, "leave-year in January"); shot(hr, "leave_year_jan", False)
    b.close()

print(f"\n{len(passed)} passed, {len(failures)} failed")
sys.exit(1 if failures else 0)
