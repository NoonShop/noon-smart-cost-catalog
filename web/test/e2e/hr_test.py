"""HR screens in a browser, against the real database (started by run_hr.sh).

Checks the numbers HR acts on (payroll of the last period, attendance statuses, the home counters),
what an ordinary employee can and cannot see, and the request → approval → payroll approval flow.
"""
import datetime, os, subprocess, sys
from playwright.sync_api import sync_playwright

URL = "http://127.0.0.1:4180/"
DB = os.environ["E2E_DB"]
CHROME = os.environ.get("CHROME")
HR_TABS = ["", "attendance", "requests", "employees", "payroll", "reports", "forms", "shifts", "rules", "devices", "audit"]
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
              "منى": ("5,900", "—", "100", "—"), "كريم": ("6,000", "—", "—", "—")}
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
    b.close()

print(f"\n{len(passed)} passed, {len(failures)} failed")
sys.exit(1 if failures else 0)
