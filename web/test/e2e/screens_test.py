"""Every screen, for five roles, against the real database filled by all of db/tests (run_screens.sh).
A screen fails on a JS error, an API error, a red error box, a page still loading after 8 s, or (phone) a page wider than the screen."""
import json, os, sys
from playwright.sync_api import sync_playwright

URL = "http://127.0.0.1:4180/"
ROUTES = ["", "catalog", "catalog?filter=review", "product/N81000X", "check", "review",
          *[f"noon-tools/{t}" for t in ["overview", "restock", "stock", "shortage", "ads", "liquidation", "new"]],
          *[f"profit/{t}" for t in ["net", "offers", "campaign", "profit", "returns", "costs"]],
          *[f"team/{t}" for t in ["mine", "me", "tasks", "boss", "distribute", "monitor", "rules", "reports", "log"]],
          *[f"monitor/{t}" for t in ["live", "alerts", "shots", "attendance", "apps", "reports", "devices", "people"]],
          "my-pc", "import", "exports", "account-kpis", "noon-recon",
          *[f"settings/{t}" for t in ["pricing", "buyers", "team", "notify", "health", "users", "access"]],
          *[f"hr/{t}" for t in ["", "attendance", "requests", "employees", "payroll", "reports", "forms", "shifts", "rules",
                                "devices", "audit", "me", "my-attendance", "my-pc", "request", "my-pay", "app"]]]
ROLES = [("admin@test", True), ("hr@test", False), ("staff1@test", True), ("editor@test", False), ("supervisor@test", False)]
DESKTOP = dict(viewport={"width": 1440, "height": 900}, locale="ar-EG")
PHONE = dict(viewport={"width": 390, "height": 844}, is_mobile=True, has_touch=True, locale="ar-EG")

fails, seen = [], 0
with sync_playwright() as pw:
    b = pw.chromium.launch(executable_path=os.environ.get("CHROME") or None, args=["--no-sandbox"])
    for email, phone_too in ROLES:
        for view, opts in [("desktop", DESKTOP)] + ([("phone", PHONE)] if phone_too else []):
            ctx = b.new_context(**opts); p = ctx.new_page(); errs = []
            p.on("pageerror", lambda e: errs.append(f"pageerror: {e}"))
            p.on("response", lambda r: ("/rest/v1/" in r.url or "/auth/v1/" in r.url) and r.status >= 400
                 and errs.append(f"api {r.status}: {r.url.split('/v1/', 1)[1][:100]}"))
            p.goto(URL); p.wait_for_selector("input[type=password]")
            p.locator("input").first.fill(email); p.locator("input[type=password]").fill("secret123")
            p.locator(".tag-go").first.click()
            p.wait_for_selector("nav a, .sidebar a, aside a", timeout=20000)
            for r in ROUTES:
                errs.clear(); seen += 1
                p.goto(URL + "#/" + r); p.wait_for_timeout(700)
                try: p.wait_for_function("!document.querySelector('.loading')", timeout=8000)
                except Exception: errs.append("still loading after 8 s")
                errs += [f"error box: {t.strip()[:150]}" for t in p.locator(".alert-bad, .hr-app .err").all_inner_texts() if t.strip()]
                if view == "phone":
                    over = p.evaluate("document.documentElement.scrollWidth - window.innerWidth")
                    if over > 2: errs.append(f"{over}px wider than the phone")
                if errs:
                    fails.append((email, view, r or "/", list(dict.fromkeys(errs))))
            ctx.close()
    b.close()

for email, view, r, e in fails:
    print(f"FAIL {email} {view} #/{r}: " + " | ".join(e[:4]))
print(f"{seen} screens, {len(fails)} with problems")
sys.exit(1 if fails else 0)
