"""HR screens in a browser, against the real database (started by run_hr.sh).

Checks the numbers HR acts on (payroll of the last period, attendance statuses, the home counters),
what an ordinary employee can and cannot see, and the request → approval → payroll approval flow.
"""
import datetime, os, subprocess, sys
from playwright.sync_api import sync_playwright

URL = "http://127.0.0.1:4180/"
DB = os.environ["E2E_DB"]
CHROME = os.environ.get("CHROME")
HR_TABS = ["", "attendance", "requests", "employees", "payroll", "leave-year", "calendar", "announcements", "assets", "onboarding", "recruitment", "services", "org", "reviews", "training", "policies", "complaints", "reports", "forms", "shifts", "rules", "devices", "audit"]
ME_TABS = ["me", "my-attendance", "request", "my-services", "my-pay", "my-file", "app"]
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
    kpi = hr.inner_text(".db-kpis [data-k=here]"); n_of = lambda k: hr.locator(f".db-donut [data-k={k}] b").inner_text()
    if is_friday:
        check("home: a day off says so, nobody «مش على البصمة»", "النهارده راحة" in kpi and hr.locator("[data-k=noPunch]").count() == 0, kpi)
    else:
        off = hr.inner_text("[data-k=noPunch]")
        check("home: كريم and the admin are «مش على البصمة», nobody absent", "كريم" in off and "مدير الاختبار" in off and n_of("absent") == "0", off)
        check("home: the 3 who punched today, out of 3", "من 3" in kpi and hr.inner_text(".db-kpis [data-k=here] b") == "3", kpi)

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

    # ---------- 0122 ----------
    # the review before approving, and an exception right there
    open_hr(hr, "payroll")
    body = hr.inner_text("body")
    check("payroll review: lists what needs a look", "المراجعة قبل الاعتماد" in body, body[:600]); shot(hr, "review")
    # paying the approved month
    hr.click("button[aria-label='الفترة اللي قبلها']"); hr.wait_for_selector("h2:has-text('صرف المرتبات')", timeout=10000)
    pc = hr.locator(".card", has=hr.locator("h2:has-text('صرف المرتبات')"))
    pc.locator("label.f:has-text('الطريقة') select").select_option("instapay")
    pc.locator(".between", has=hr.locator("b:text-is('أحمد')")).last.locator("button:has-text('اتصرف')").click(); hr.wait_for_timeout(1200)
    check("payout: one employee, the approved net", sql("select amount || '|' || method from public.hr_salary_payments") == "6000.00|instapay", sql("select * from public.hr_salary_payments"))
    pc.locator("button:has-text('اتصرف للكل')").click(); hr.wait_for_timeout(1500)
    check("payout: the rest at once (not the zero net)", sql("select count(*) from public.hr_salary_payments") == sql("select count(*) from public.hr_payroll_runs r, jsonb_array_elements(r.data->'lines') l where (l->>'net')::numeric > 0")); shot(hr, "payout")
    hr.click("button:has-text('افتح الشهر تاني')"); hr.wait_for_timeout(600)
    check("payout: a paid month stays closed", sql("select count(*) from public.hr_payroll_runs") == "1")
    open_hr(emp, "my-pay"); check("payout: the employee sees it", "اتصرف InstaPay" in emp.inner_text("body"), emp.inner_text("body")[:400])
    check("payout: he is notified", sql("select count(*) from public.notifications where code = 'hr_paid' and title like '%مرتبك اتصرف%'") == "1")

    # an appeal on a missing punch, and a quick exception
    day1 = sql(f"select max(punched_at::date) from public.hr_punches where device_user_id = '101' and punched_at::date < '{today}'")
    if day1 > prev_to:
        sql(f"delete from public.hr_punches where device_user_id = '101' and punched_at::date = '{day1}' and punched_at::time > '12:00'")
        open_hr(emp, "my-attendance"); emp.locator("tr:has-text('بصمة ناقصة') button:has-text('اعترض')").first.click()
        emp.locator(".modal textarea").fill("نسيت أبصم انصراف"); emp.locator(".modal label.f:has-text('مشيت') input").fill("19:00"); shot(emp, "appeal", False)
        emp.locator(".modal button:has-text('ابعت الاعتراض')").click(); emp.wait_for_selector("text=اعتراضك مستني الرد", timeout=10000)
        open_hr(hr, "requests"); shot(hr, "appeals", False)
        hr.locator("button:has-text('ضيف البصمة دي')").click(); hr.wait_for_timeout(1500)
        check("appeal: HR adds the punch he asked for", sql(f"select count(*) from public.hr_punches where device_user_id = '101' and punched_at = '{day1} 19:00'") == "1")
        open_hr(emp, "my-attendance"); check("appeal: he sees it accepted", "اتقبل اعتراضك" in emp.inner_text("body")); page_ok(emp, "my attendance after")
        sql(f"delete from public.hr_punches where device_user_id = '103' and punched_at::date = '{day1}'")
        open_hr(hr, f"attendance?d={day1}"); r = hr.locator("table.t tbody tr", has=hr.locator("th:text-is('منى')"))
        check("quick exception: only in front of who needs it", hr.locator("table.t tbody button:text-is('استثناء')").count() == 1, str(hr.locator("table.t tbody button:text-is('استثناء')").count()))
        r.locator("button:text-is('استثناء')").click(); hr.locator(".modal label.f:has-text('أو اكتب السبب') input").fill("كانت تعبانة"); shot(hr, "exception", False)
        hr.locator(".modal button:has-text('ماتخصمش اليوم ده')").click(); hr.wait_for_timeout(1500)
        check("quick exception: saved with its reason", sql(f"select reason || waive_deduction from public.hr_exceptions where day = '{day1}'") == "كانت تعبانةtrue" and "كانت تعبانة" in r.inner_text(), r.inner_text())

    # announcements
    open_hr(hr, "announcements"); hr.locator("label.f:has-text('العنوان') input").fill("اجتماع بكرة"); hr.locator("label.f:has-text('التفاصيل') textarea").fill("الساعة 10 في المعرض")
    hr.click("button:has-text('ابعت الإعلان')"); hr.wait_for_selector("text=قراه 0 من", timeout=10000)
    open_hr(emp, "me"); emp.click("button:has-text('قريته')"); emp.wait_for_timeout(1200)
    check("announcement: read by the employee", sql("select count(*) from public.hr_announcement_reads") == "1"); shot(emp, "me_ann")
    open_hr(hr, "announcements"); check("announcement: HR sees who read it", "قراه 1 من" in hr.inner_text("body")); shot(hr, "announcements")

    # custody blocks the settlement
    open_hr(hr, "assets"); hr.locator("label.f:has-text('الموظف') select").select_option(label="كريم"); hr.locator("label.f:has-text('العهدة') input").fill("لابتوب ديل"); hr.click("button:has-text('سجّل العهدة')"); hr.wait_for_timeout(1200)
    check("custody saved", sql("select name from public.hr_assets") == "لابتوب ديل"); shot(hr, "assets")
    open_hr(hr, f"employee/{kid}"); hr.click("button:has-text('تسوية')"); hr.wait_for_timeout(300)
    check("custody: settlement waits for it", hr.locator(".modal button:has-text('أكّد التسوية')").is_disabled() and "لابتوب ديل" in hr.locator(".modal").inner_text())
    hr.click("button[aria-label='قفل']"); hr.click(".tabs button:has-text('العهدة')"); hr.click("button:text-is('رجّعها')"); hr.click("button:text-is('رجعت')"); hr.wait_for_timeout(1000)
    check("custody returned", sql("select outcome from public.hr_assets") == "returned")

    # hiring → a new employee with his steps and probation
    open_hr(hr, "recruitment"); hr.click("button:has-text('+ متقدم جديد')"); m = hr.locator(".modal")
    m.locator("label.f:has-text('الاسم') input").fill("سارة محمود"); m.locator("label.f:has-text('الوظيفة') input").fill("خدمة عملاء"); m.locator("label.f:has-text('ميعاد المقابلة') input").fill(f"{today}T14:30")
    m.locator("button:text-is('احفظ')").click(); hr.wait_for_selector("text=سارة محمود", timeout=8000)
    check("candidate: goes to interview", sql("select stage from public.hr_candidates") == "interview" and "2:30 م" in hr.inner_text("body")); shot(hr, "recruitment", False)
    hr.click("button:text-is('عيّنه')"); hr.wait_for_function("location.hash.includes('/hr/employee/')", timeout=15000); hr.wait_for_timeout(500)
    check("hired: she has an employee file", sql("select job_title from public.hr_employees where full_name = 'سارة محمود'") == "خدمة عملاء"); page_ok(hr, "new employee's page")
    open_hr(hr, "onboarding"); hr.locator("button:has-text('خطوة')").first.click(); hr.locator("label.check").first.click(); hr.wait_for_timeout(1000)
    hr.locator("button:text-is('احفظ')").first.click(); hr.wait_for_timeout(1000)
    check("onboarding: a step ticked and the probation date saved", sql("select count(*) from public.hr_onboarding") == "1" and sql("select probation_end is not null from public.hr_employees where full_name = 'سارة محمود'") == "t"); shot(hr, "onboarding")

    # two of one team on leave the same day
    sql("update public.hr_employees set team_id = (select id from public.hr_teams order by id limit 1) where code in ('102', '103')")
    sql(f"insert into public.hr_requests (employee_id, type, start_date, end_date, status) select id, 'annual', '{work}', '{work}', case code when '102' then 'approved' else 'pending' end from public.hr_employees where code in ('102', '103')")
    open_hr(hr, "requests"); check("team overlap: warned", "من نفس فريق" in hr.inner_text("body"), hr.inner_text("body")[:500])
    open_hr(hr, "calendar"); hr.click("button[aria-label='الأسبوع اللي بعده']"); hr.wait_for_timeout(300)
    # the week is Saturday → Friday: past the end of next week (this Friday + 7) → one more
    if work > t0 + datetime.timedelta(days=(4 - t0.weekday()) % 7 + 7): hr.click("button[aria-label='الأسبوع اللي بعده']"); hr.wait_for_timeout(300)
    body = hr.inner_text("body"); check("calendar: the leave and the waiting one", "إجازة اعتيادية" in body or "إجازة سنوية" in body and "مستني الموافقة" in body, body[-600:]); shot(hr, "calendar")
    sql("delete from public.hr_requests where status = 'pending'")
    open_hr(hr, "devices"); shot(hr, "nav", False)
    top = [t.strip() for t in hr.locator(".hr-tabs:not(.hr-subtabs) a").all_inner_texts()]; sub = [t.strip() for t in hr.locator(".hr-subtabs a").all_inner_texts()]
    check("menu: 9 sections in one row, the pages inside", len(top) == 9 and sub == ["القواعد", "الورديات", "أجهزة البصمة", "السجل"] and hr.locator(".hr-tabs a.on").all_inner_texts()[0].strip() == "الإعدادات", f"{top} {sub}")
    reach = set()
    for i in range(len(top)):
        hr.locator(".hr-tabs:not(.hr-subtabs) a").nth(i).click(); hr.wait_for_timeout(400)
        reach |= {hr.evaluate("location.hash")} | set(hr.locator(".hr-subtabs a").evaluate_all("l => l.map(a => a.getAttribute('href'))"))
    want = {"#/hr" + (f"/{t}" if t else "") for t in HR_TABS + ME_TABS}
    check("menu: every page can be reached", want <= reach, str(want - reach))
    for t in ["", "payroll", "calendar"]: open_hr(hr, t); page_ok(hr, f"HR «{t or 'home'}» after")
    shot(hr, "tabs", False)

    # ---------- 0124: services, file, complaints, policies, reviews, training, org, Excel ----------
    open_hr(emp, "my-services"); emp.locator("label.f:has-text('المبلغ') input").fill("3000"); emp.locator("label.f:has-text('القسط') input").fill("1000"); emp.click("button:has-text('ابعت الطلب')")
    emp.wait_for_selector(".list .item:has-text('سلفة 3,000')", timeout=10000)
    emp.click("button.pill:text-is('مصروفات')"); emp.locator("label.f:has-text('المبلغ') input").fill("250"); emp.click("button:has-text('ابعت الطلب')"); emp.wait_for_selector(".list .item:has-text('مصروفات 250')", timeout=10000)
    emp.click("button.pill:has-text('شهادة')"); emp.locator("label.f:has-text('مقدمة') input").fill("بنك مصر"); emp.click("button:has-text('ابعت الطلب')"); emp.wait_for_selector(".list .item:has-text('بنك مصر')", timeout=10000)
    emp.locator("label.check:has-text('من غير اسمي') input").check(); emp.locator(".card:has(h2:text-is('شكوى أو اقتراح')) textarea").fill("المكتب محتاج مروحة"); emp.locator(".card:has(h2:text-is('شكوى أو اقتراح')) button.primary").click(); emp.wait_for_timeout(1200)
    check("services: three requests and an anonymous complaint", sql("select count(*) from public.hr_services") == "3" and sql("select count(*) from public.hr_complaints where employee_id is null") == "1"); page_ok(emp, "my services after"); shot(emp, "my_services")
    born = t0 + datetime.timedelta(days=5)   # so his birthday is always within the two weeks shown on the home page
    if (born.month, born.day) == (2, 29): born += datetime.timedelta(days=1)
    open_hr(emp, "my-file"); emp.locator("label.f:has-text('الرقم القومي') input").fill(f"295{born:%m%d}1234567"); emp.wait_for_timeout(200)
    check("file: the birth date comes from the national id", emp.locator("label.f:has-text('تاريخ الميلاد') input").input_value() == f"1995-{born:%m-%d}")
    emp.locator("label.f:has-text('العنوان') input").fill("مدينة نصر"); emp.locator("label.f:has-text('بتقبض إزاي') select").select_option("instapay"); emp.locator("label.f:has-text('حساب') input").fill("ahmed@instapay")
    emp.click("button:has-text('احفظ البيانات')"); emp.wait_for_timeout(1500)
    check("file: saved, and the locked fields are locked", sql("select address || pay_account from public.hr_employee_info") == "مدينة نصرahmed@instapay" and emp.locator("label.f:has-text('الرقم القومي') input").is_disabled())

    open_hr(hr, "services"); shot(hr, "services", False)
    card = hr.locator(".card", has=hr.locator("text=/قسط 1,000/")).last; card.locator("label.f:has-text('المبلغ') input").fill("2000"); card.locator("label.f:has-text('القسط') input").fill("500"); card.locator("button:text-is('وافق')").click(); hr.wait_for_timeout(1800)
    check("services: the loan is made with HR's numbers", sql(f"select amount || '|' || installment from public.hr_loans where employee_id = '{aid}'") == "2000.00|500.00", sql("select * from public.hr_loans"))
    hr.locator(".card", has=hr.locator("text=/مصروفات 250/")).last.locator("button:text-is('وافق')").click(); hr.wait_for_timeout(1800)
    check("services: the expense goes with the pay", sql("select kind || amount from public.hr_adjustments") == "expense250.00", sql("select * from public.hr_adjustments"))
    pk = sql("select period_key from public.hr_adjustments"); open_hr(hr, f"employee/{aid}"); hr.click(".tabs button:has-text('المرتب')"); hr.wait_for_timeout(300)
    check("services: the pay slip shows the expense", "مصروفات راجعالك" in hr.inner_text("body")); hr.click(".tabs button:has-text('البيانات')"); hr.wait_for_timeout(300); shot(hr, "info")
    hr.locator("label.f:has-text('نوع العقد') select").select_option("fixed"); hr.locator("label.f:has-text('نهاية العقد') input").fill((t0 + datetime.timedelta(days=10)).isoformat()); hr.locator("label.f:has-text('مديره المباشر') select").select_option(label="بسمة")
    hr.click("button:has-text('احفظ البيانات')"); hr.wait_for_timeout(1500); check("file: HR sets the contract and the manager", sql("select contract_type from public.hr_employee_info where manager_id is not null") == "fixed")
    hr.click(".tabs button:has-text('الطلبات والتقييم')"); hr.wait_for_timeout(300); page_ok(hr, "employee page: requests and reviews")
    open_hr(hr, "org"); check("org chart: أحمد under بسمة", "أحمد" in hr.locator("ul.org ul").inner_text()); shot(hr, "org", False)
    hr.click("button:has-text('حدد المديرين')"); hr.locator("select[aria-label='مدير بسمة']").select_option(label="أحمد"); hr.wait_for_timeout(1200)
    check("org chart: no circles", sql(f"select count(*) from public.hr_employee_info where employee_id = '{bid}' and manager_id = '{aid}'") == "0")
    open_hr(hr, "complaints"); check("complaints: anonymous", "من غير اسم" in hr.inner_text("body") and "أحمد" not in hr.locator(".page").inner_text()); hr.click("button:text-is('اقفلها')"); hr.wait_for_timeout(1000)
    check("complaints: closed", sql("select status from public.hr_complaints") == "closed")
    open_hr(hr, "policies"); hr.click("button:has-text('+ لايحة')"); hr.click("button:has-text('ابدأ من قواعد الحضور')"); hr.wait_for_timeout(200); shot(hr, "policy_form", False); hr.click("button:text-is('انشرها')"); hr.wait_for_selector("text=وافق عليها 0 من", timeout=10000)
    open_hr(emp, "me"); shot(emp, "me_new"); emp.click("button:has-text('لايحة الحضور والانصراف')"); emp.click("button:has-text('قريت وموافق')"); emp.wait_for_timeout(1500)
    check("policies: the employee agreed", sql("select count(*) from public.hr_policy_reads") == "1"); page_ok(emp, "me after the policy")
    open_hr(hr, "policies"); check("policies: HR sees it", "وافق عليها 1 من" in hr.inner_text("body")); shot(hr, "policies", False)
    open_hr(hr, "reviews"); hr.click("button:has-text('+ تقييم')"); m = hr.locator(".modal"); m.locator("label.f:has-text('الموظف') select").select_option(label="أحمد")
    for g in m.locator("[role=group]").all(): g.locator("button").nth(3).click()
    shot(hr, "review_form", False); m.locator("button:has-text('اعتمده وابعته')").click(); hr.wait_for_timeout(1500)
    check("review: 4 of 5 everywhere = 80%", sql("select total || status from public.hr_reviews") == "80final"); shot(hr, "reviews", False)
    open_hr(hr, "training"); hr.click("button:has-text('+ تدريب')"); m = hr.locator(".modal"); m.locator("label.f:has-text('التدريب') input").fill("خدمة العملاء"); m.locator("label.f:has-text('من يوم') input").fill((t0 + datetime.timedelta(days=4)).isoformat()); m.locator("button:text-is('الكل')").click(); m.locator("button:has-text('سجّل التدريب')").click(); hr.wait_for_timeout(1500)
    check("training: for everyone", int(sql("select count(*) from public.hr_trainings")) >= 5); shot(hr, "training", False)
    open_hr(emp, "my-file"); emp.wait_for_selector("text=80%", timeout=8000); emp.click("button:text-is('اطّلعت عليه')"); emp.wait_for_timeout(1200)
    check("review: he saw it", sql("select acknowledged_at is not null from public.hr_reviews") == "t"); page_ok(emp, "my file after"); shot(emp, "my_file")
    # the Excel sheet: down, filled, up
    open_hr(hr, "employees"); hr.click("button:has-text('كمّل البيانات من Excel')")
    with hr.expect_download() as dl: hr.click(".modal button:has-text('نزّل الشيت')")
    dl.value.save_as("/tmp/emps.xlsx"); hr.wait_for_timeout(300)
    hr.set_input_files(".modal input[type=file]", "/tmp/emps.xlsx"); hr.wait_for_selector("text=مفيش تغييرات في الشيت", timeout=10000); check("excel: the sheet as it is changes nothing", hr.locator(".modal .err").count() == 0, "".join(hr.locator(".modal .err").all_inner_texts()))
    open("/tmp/emps.csv", "w").write("الكود,تاريخ التعيين,تاريخ الميلاد,النوع,الموبايل,العنوان\n103,15/3/2024,1998-05-01,أنثى,01001234567,\n104,99/99/2024,,,,المعادي\n999,1/1/2024,,,,\n")
    hr.set_input_files(".modal input[type=file]", "/tmp/emps.csv"); hr.wait_for_selector("text=5 تغيير", timeout=10000); shot(hr, "excel", False)
    check("excel: says what will not be saved", "تاريخ مش مفهوم" in hr.locator(".modal .err").inner_text() and "999" in hr.locator(".modal .err").inner_text(), hr.locator(".modal").inner_text())
    hr.click("button:has-text('احفظ التغييرات')"); hr.wait_for_timeout(2500)
    check("excel: saved", sql("select e.hire_date || '|' || i.birth_date || '|' || i.gender || '|' || e.phone from public.hr_employees e join public.hr_employee_info i on i.employee_id = e.id where e.code = '103'") == "2024-03-15|1998-05-01|female|01001234567" and sql("select address from public.hr_employee_info i join public.hr_employees e on e.id = i.employee_id where e.code = '104'") == "المعادي")
    open_hr(hr, "reports")
    for t in ["القوى العاملة", "الأرصدة والسلف"]: hr.click(f"button.pill:text-is('{t}')"); hr.wait_for_timeout(500); shot(hr, "rep_" + str(len(t)), False)
    page_ok(hr, "reports: workforce and balances")
    # the home page on a working day, with something waiting
    sql(f"insert into public.hr_requests (employee_id, type, start_date, end_date, status, reason) select id, 'annual', '{work}', '{work}', 'pending', 'فرح' from public.hr_employees where code = '103'")
    emp2 = "كارت شخصي"; sql(f"insert into public.hr_services (employee_id, kind, details) values ('{aid}', 'other', '{emp2}')")
    open_hr(hr, ""); body = hr.inner_text("body"); page_ok(hr, "home, full")
    check("home: waiting for a decision", "طلبات مستنية ردك" in body and "فرح" in body and emp2 in body); check("home: the contract that ends and the training ahead", "عقد أحمد بيخلص" in body and "تدريب خدمة العملاء" in body, body[-1500:]); check("home: his birthday", "عيد ميلاد" in body)
    wd = t0 - datetime.timedelta(days=1) if is_friday else t0
    hr.clock.set_fixed_time(datetime.datetime(wd.year, wd.month, wd.day, 15, 0)); open_hr(hr, ""); hr.wait_for_timeout(500); shot(hr, "dash")
    n = int(hr.locator(".db-donut [data-k=ontime] b").inner_text()); hr.click(".db-donut [data-k=ontime]"); check("home: a status lists its people", n > 0 and hr.locator(".db-person").count() == n, str(n))
    hr.set_viewport_size({"width": 390, "height": 844}); open_hr(hr, ""); hr.wait_for_timeout(400); shot(hr, "dash_m")
    check("home: fits a phone", hr.evaluate("document.documentElement.scrollWidth <= 392"), str(hr.evaluate("document.documentElement.scrollWidth")))
    hr.set_viewport_size({"width": 1440, "height": 900})
    # the figures open what they count
    open_hr(hr, ""); href = hr.locator(".db-kpis [data-k=late]").get_attribute("href"); check("home: «late» links to the late only", href == "#/hr/attendance?s=late", str(href))
    hr.click(".db-kpis [data-k=here]"); hr.wait_for_selector(".pill.on:has-text('حاضر')", timeout=10000)
    n = int(hr.inner_text(".pill.on:has-text('حاضر')").split("(")[1].split(")")[0]); check("attendance: only those present are listed", hr.locator("table.t tbody tr").count() == n and n > 0, str(n)); shot(hr, "att_here", False)
    open_hr(hr, "payroll?f=ded"); page_ok(hr, "payroll, those with deductions")
    # a new punch shows by itself
    open_hr(hr, ""); hr.wait_for_selector(".db-kpis");
    before = hr.inner_text(".db-kpis [data-k=ask] b"); sql(f"insert into public.hr_services (employee_id, kind, details) values ('{aid}', 'other', 'طلب جه لوحده')")
    hr.clock.set_fixed_time(datetime.datetime(wd.year, wd.month, wd.day, 15, 4))
    try: hr.wait_for_selector("text=طلب جه لوحده", timeout=45000); came = True
    except Exception: came = False
    check("home: refreshes by itself", came and int(hr.inner_text(".db-kpis [data-k=ask] b")) == int(before) + 1, before)
    # attendance sheet for any dates
    import openpyxl
    def att_sheet(a, z, name=None):
        open_hr(hr, "attendance"); hr.click("button:has-text('نزّل شيت Excel')"); hr.wait_for_selector(".modal")
        hr.locator(".modal input[type=date]").nth(0).fill(a); hr.locator(".modal input[type=date]").nth(1).fill(z)
        if name: hr.locator(".modal select").nth(1).select_option(label=name)
        shot(hr, "att_sheet", False)
        with hr.expect_download(timeout=30000) as dl: hr.click(".modal button:has-text('نزّل Excel')")
        path = "/tmp/att_sheet.xlsx"; dl.value.save_as(path); wb_ = openpyxl.load_workbook(path)
        return [[dict(zip([c.value for c in ws[1]], [c.value for c in r])) for r in ws.iter_rows(min_row=2)] for ws in (wb_["ملخص"], wb_["يوم بيوم"])]
    sums, dd = att_sheet(prev_from, prev_to)
    dates = {r["التاريخ"].date().isoformat() for r in dd}
    check("attendance sheet: exactly the chosen dates", min(dates) == prev_from and max(dates) == prev_to, f"{min(dates)} {max(dates)}")
    check("attendance sheet: the summary adds up the days", all(s_["أيام الغياب"] == sum(1 for r in dd if r["الموظف"] == s_["الموظف"] and r["الحالة"] == "غياب") and s_["دقايق التأخير"] == sum(r["تأخير (دقيقة)"] or 0 for r in dd if r["الموظف"] == s_["الموظف"]) for s_ in sums) and len(sums) > 1, str(sums)[:300])
    open_hr(hr, "attendance?v=month"); hr.click("button[aria-label='الفترة اللي قبلها']"); hr.wait_for_timeout(400)
    diff = [(s_["الموظف"], s_["أيام الحضور"], s_["أيام الغياب"], s_["مرات التأخير"]) for s_ in sums if hr.locator("table.t tbody tr", has=hr.locator(f"th:text-is('{s_['الموظف']}')")).count() and [row_cells(hr, s_["الموظف"])[k] for k in ("حضر", "غياب", "تأخير")] != [str(s_["أيام الحضور"]), str(s_["أيام الغياب"]), str(s_["مرات التأخير"])]]
    check("attendance sheet: same numbers as the monthly page", not diff, str(diff)[:300])
    withp = [r for r in dd if r["حضور"] and r["انصراف"] and "نص الليل" not in (r["ملاحظات"] or "")]; r = withp[0]
    code = r["الكود"]; got = sql(f"select to_char(min(p.punched_at),'HH24:MI') || ' ' || to_char(max(p.punched_at),'HH24:MI') from public.hr_punches p join public.hr_employees e on coalesce(e.device_user_id, e.code) = p.device_user_id and (e.device_sn is null or e.device_sn = p.device_sn) where e.code = '{code}' and p.punched_at::date = '{r['التاريخ'].date()}'")
    check("attendance sheet: times are the punches", f"{r['حضور'].strftime('%H:%M')} {r['انصراف'].strftime('%H:%M')}" == got, f"{r} {got}")
    one_s, one_d = att_sheet(late_day, late_day, sums[0]["الموظف"]); check("attendance sheet: one employee, one day", len(one_s) == 1 and len(one_d) == 1, f"{len(one_s)} {len(one_d)}")
    old = (datetime.date.fromisoformat(today) - datetime.timedelta(days=800)).isoformat(); sql(f"insert into public.hr_punches (device_sn, device_user_id, punched_at, source) select coalesce(device_sn,''), coalesce(device_user_id, code), ('{old} ' || t)::timestamp, 'device' from public.hr_employees, unnest(array['10:07','19:11']) t where full_name = '{sums[0]['الموظف']}' on conflict do nothing")
    _, od = att_sheet(old, old, sums[0]["الموظف"]); check("attendance sheet: a year not loaded yet", len(od) == 1 and (od[0]["الحالة"] == "إجازة أسبوعية" or od[0]["حضور"].strftime("%H:%M") == "10:07"), str(od))
    sql(f"delete from public.hr_punches where punched_at::date = '{old}'")
    # loading never hangs: a request with no answer is asked again, and a dead server gives an error with a button
    asked = []
    def first_hangs(route):
        asked.append(1)
        if len(asked) > 1: route.continue_()
    hr.route("**/rest/v1/hr_punches*", first_hangs); hr.goto(URL + "#/hr"); hr.reload()
    try: hr.wait_for_selector("text=التحميل بياخد وقت أطول", timeout=15000); slow = True
    except Exception: slow = False
    check("loading: says it is taking long", slow)
    try: hr.wait_for_selector(".db-kpis", timeout=30000); came = True
    except Exception: came = False
    check("loading: a request that never answers is asked again", came and len(asked) >= 2, str(len(asked))); hr.unroute("**/rest/v1/hr_punches*")
    hr.route("**/rest/v1/hr_*", lambda r: r.abort()); hr.reload()
    try: hr.wait_for_selector("button:has-text('جرّب تاني')", timeout=15000); told = "مش بيرد" in hr.inner_text(".hr-app .err")
    except Exception: told = False
    check("loading: no connection gives an error and a button", told); shot(hr, "load_error", False); hr.unroute("**/rest/v1/hr_*")
    if told: hr.click("button:has-text('جرّب تاني')")
    try: hr.wait_for_selector(".db-kpis", timeout=15000); came = True
    except Exception: came = False
    check("loading: the button loads the page", came)
    # more than one page of punches: every one arrives, once
    sql("insert into public.hr_punches (device_sn, device_user_id, punched_at, source) select 'BULK', (g % 50)::text, date_trunc('day', now()::timestamp) - interval '20 days' + (g / 100) * interval '1 minute', 'device' from generate_series(1, 8200) g on conflict do nothing")
    want = int(sql("select count(*) from public.hr_punches where device_sn = 'BULK'")); ids = []
    def grab(r):
        if "/hr_punches?" in r.url and r.request.method == "GET":
            try: ids.extend(x["id"] for x in r.json() if x["device_sn"] == "BULK")
            except Exception as e: ids.append(str(e))
    hr.on("response", grab); open_hr(hr, "")
    try: hr.wait_for_selector(".db-kpis", timeout=15000)
    except Exception: pass
    hr.remove_listener("response", grab); check("loading: pages of punches miss nothing", len(set(ids)) == want == len(ids) and want > 4000, f"{len(set(ids))}/{len(ids)} of {want}")
    sql("delete from public.hr_punches where device_sn = 'BULK'")
    emp.set_viewport_size({"width": 390, "height": 844})
    for t in ["me", "my-services", "my-file"]:
        open_hr(emp, t); shot(emp, "m_" + t); check(f"phone: {t} fits", emp.evaluate("document.documentElement.scrollWidth <= 392"), str(emp.evaluate("document.documentElement.scrollWidth")))
    for p_ in (hr, emp): p_.set_viewport_size({"width": 1440, "height": 900})
    sql("delete from public.hr_requests where status = 'pending'")

    # January: the employee's card
    # the card asks about the leave year that ended (payroll from the 28th: 28 Dec → 27 Dec). Its days must be in the seed:
    # in the first 3 payroll months that is last year, as today; later it is this year, asked next January (the days after
    # today have no punches then and count as absence, so early in a year that January would find nothing left)
    pay_month = t0.month % 12 + 1 if t0.day >= 28 else t0.month
    leave_year = t0.year + 1 if (t0.month == 12 and t0.day >= 28) else t0.year
    jan_at, card_year = ((datetime.datetime(t0.year, t0.month, t0.day, 9, 0), leave_year - 1) if pay_month <= 3
                         else (datetime.datetime(year + 1, 1, 5, 9, 0), year))
    emp.clock.set_fixed_time(jan_at); open_hr(emp, "me")
    try: emp.wait_for_selector("text=رحّلهم", timeout=15000)
    except Exception: pass
    check("January: he is asked «carry or cash»", "رحّلهم" in emp.inner_text("body") and f"من {card_year}" in emp.inner_text("body"), emp.inner_text("body")[:500]); shot(emp, "january")
    hr.clock.set_fixed_time(jan_at); open_hr(hr, "")
    try: hr.wait_for_selector("text=لسه ماتقفلش", timeout=15000); told = True   # the home page counts everyone's year first
    except Exception: told = False
    check("January: HR is reminded", told); open_hr(hr, "leave-year"); page_ok(hr, "leave-year in January"); shot(hr, "leave_year_jan", False)
    b.close()

print(f"\n{len(passed)} passed, {len(failures)} failed")
sys.exit(1 if failures else 0)
