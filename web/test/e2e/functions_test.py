"""The server functions the site calls, run for real (Deno) against the real database, through the site.

GitHub and the phones' push services are stand-ins (fakes.py): the test reads what reached them.
Push is checked like a phone would: the test makes its own keys, decrypts what arrives (RFC 8291) and checks the
VAPID signature (RFC 8292).
"""
import base64, json, os, subprocess, sys, urllib.request
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.asymmetric.utils import encode_dss_signature
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.kdf.hkdf import HKDF
from playwright.sync_api import sync_playwright

URL = "http://127.0.0.1:4180/"; FAKES = "http://127.0.0.1:4290"
DB = os.environ["E2E_DB"]; CHROME = os.environ.get("CHROME")
failures, passed = [], []


def sql(q):
    return subprocess.run(["psql", "-X", "-At", "-d", DB, "-c", q], check=True, capture_output=True, text=True).stdout.strip()


def check(name, ok, detail=""):
    (passed if ok else failures).append(name if ok else f"{name}: {detail}")
    print(("ok   " if ok else "FAIL ") + name + ("" if ok else f" — {detail}"))


def calls(kind=None):
    c = json.loads(urllib.request.urlopen(FAKES + "/calls").read())
    return [x for x in c if kind is None or x["kind"] == kind]


def reset():
    urllib.request.urlopen(urllib.request.Request(FAKES + "/reset", data=b"", method="POST"))


def b64u(b): return base64.urlsafe_b64encode(b).rstrip(b"=").decode()
def unb64u(s): return base64.urlsafe_b64decode(s + "=" * (-len(s) % 4))


def login(browser, email):
    ctx = browser.new_context(viewport={"width": 1440, "height": 900}, locale="ar-EG")
    p = ctx.new_page(); p.errs = []
    p.on("pageerror", lambda e: p.errs.append(f"pageerror: {e}"))
    p.goto(URL); p.wait_for_selector("input[type=password]")
    p.locator("input").first.fill(email); p.locator("input[type=password]").fill("secret123")
    p.locator(".tag-go").first.click()
    p.wait_for_selector("nav a, .sidebar a, aside a", timeout=20000)
    return p


def call_fn(p, name, body=None, method="POST", auth=True):
    """Call a function from the page, the way supabase.functions.invoke does (with this user's session)."""
    return p.evaluate("""async ([name, body, method, auth]) => {
      const k = Object.keys(localStorage).find((x) => x.startsWith('sb-') && x.endsWith('-auth-token'));
      const h = { 'Content-Type': 'application/json', apikey: 'e2e-anon' };
      if (auth) h.Authorization = 'Bearer ' + JSON.parse(localStorage[k]).access_token;
      const r = await fetch('/functions/v1/' + name, { method, headers: h, body: method === 'POST' ? JSON.stringify(body || {}) : undefined });
      let j = null; try { j = await r.json(); } catch {}
      return { status: r.status, body: j };
    }""", [name, body, method, auth])


def go(p, route):
    p.goto(URL + "#/" + route); p.reload(); p.wait_for_timeout(1500)


with sync_playwright() as pw:
    b = pw.chromium.launch(**({"executable_path": CHROME} if CHROME else {}), args=["--no-sandbox"])
    admin = login(b, "admin@test")

    # ---------- «تحديث من نون» on a product page → noon-sync-product → GitHub ----------
    reset(); go(admin, "product/E2E-1")
    admin.click("button:has-text('تحديث من نون')"); admin.wait_for_timeout(2500)
    gh = calls("github")
    check("product page: «تحديث من نون» starts noon-product.yml for this SKU",
          len(gh) == 1 and gh[0]["workflow"] == "noon-product.yml" and gh[0]["body"].get("inputs") == {"sku": "E2E-1", "account": "shop"}
          and gh[0]["path"].startswith("/repos/e2e/repo/") and gh[0]["headers"].get("authorization") == "Bearer e2e-github", str(gh))
    check("product page: the request is recorded as dispatched by the admin",
          sql("select status || '|' || requester from public.noon_product_requests where sku = 'E2E-1'") == "dispatched|المدير")
    r = call_fn(admin, "noon-sync-product", {"sku": "E2E-1"})
    check("noon-sync-product: a second request right away is refused (409)", r["status"] == 409, str(r))
    r = call_fn(admin, "noon-sync-product", {"sku": "E2E-2"})
    check("noon-sync-product: no Partner SKU → 400 with a reason", r["status"] == 400 and "Partner SKU" in (r["body"] or {}).get("message", ""), str(r))
    r = call_fn(admin, "noon-sync-product", {"sku": "NOPE"})
    check("noon-sync-product: unknown SKU → 404", r["status"] == 404, str(r))
    r = call_fn(admin, "noon-sync-product", {"sku": "E2E-1"}, auth=False)
    check("noon-sync-product: without a login → 401", r["status"] == 401, str(r))

    editor = login(b, "editor@test")
    go(editor, "product/E2E-1")
    check("editor without the permission: no «تحديث من نون» button", editor.locator("button:has-text('تحديث من نون')").count() == 0)
    r = call_fn(editor, "noon-sync-product", {"sku": "E2E-1"})
    check("editor without the permission: the function refuses (403) and records it", r["status"] == 403
          and sql("select count(*) from public.noon_product_requests where status = 'rejected' and requester = 'محرر'") == "1", str(r))
    syncer = login(b, "syncer@test")
    reset()
    r = call_fn(syncer, "noon-sync-product", {"sku": "e2e-3"})
    check("editor with «مزامنة منتج»: allowed, SKU found whatever the case", r["status"] == 202 and calls("github")[0]["body"]["inputs"] == {"sku": "E2E-3", "account": "shop"}, str(r))

    # ---------- «صحة النظام»: run-job, backup-now, sync-odoo ----------
    reset(); go(admin, "settings/health")
    runs = admin.locator("button:text-is('شغّل')")
    check("health page: three «شغّل» buttons for the admin", runs.count() == 3, str(runs.count()))
    for i in range(runs.count()):
        runs.nth(i).click(); admin.wait_for_timeout(1500)
    admin.click("button:has-text('نسخة احتياطية الآن')"); admin.wait_for_timeout(1500)
    admin.click("button:has-text('مزامنة الآن')"); admin.wait_for_timeout(1500)
    got = sorted((c["workflow"], json.dumps(c["body"].get("inputs"), sort_keys=True)) for c in calls("github"))
    wf = sorted(c["workflow"] for c in calls("github"))
    check("health page: each button starts its own workflow", wf == sorted(["noon-sync.yml", "noon-sync.yml", "notify.yml", "db-backup.yml", "scheduled-jobs.yml"]), str(got))
    check("health page: full and sales-only Noon syncs ask for the right parts",
          ("noon-sync.yml", '{"account": "shop", "only": ""}') in got and ("noon-sync.yml", '{"account": "shop", "only": "sales,orders,movement"}') in got, str(got))
    check("health page: the Odoo sync asks for the cost refresh", ("scheduled-jobs.yml", '{"account": "shop", "job": "cost-refresh"}') in got, str(got))
    check("backup-now: the request is in db_backups", sql("select count(*) from public.db_backups where trigger = 'manual'") == "1")
    check("sync-odoo: the request is in sync_requests", sql("select count(*) from public.sync_requests where status = 'dispatched'") == "1")
    r = call_fn(editor, "run-job", {"job": "notify"})
    check("run-job: not for an editor (403)", r["status"] == 403, str(r))
    r = call_fn(admin, "run-job", {"job": "rm -rf"})
    check("run-job: an unknown job is refused (400)", r["status"] == 400, str(r))
    page_errs = admin.errs + editor.errs + syncer.errs
    check("no page errors on the way", not page_errs, "; ".join(page_errs[:3]))

    # ---------- push-send: a phone subscribed, a notification waiting ----------
    reset()
    ua = ec.generate_private_key(ec.SECP256R1()); ua_pub = ua.public_key().public_bytes(serialization.Encoding.X962, serialization.PublicFormat.UncompressedPoint)
    secret = os.urandom(16)
    sql(f"""insert into public.push_subscriptions (user_id, endpoint, p256dh, auth) values
      ('00000000-0000-0000-0000-0000000000a1', '{FAKES}/push/phone', '{b64u(ua_pub)}', '{b64u(secret)}'),
      ('00000000-0000-0000-0000-0000000000a1', '{FAKES}/push/gone/old-phone', '{b64u(ua_pub)}', '{b64u(secret)}')""")
    sql("""insert into public.notifications (user_id, code, key, title, body, link)
           values ('00000000-0000-0000-0000-0000000000a1', 'item_urgent', 'e2e:1', 'بند عاجل', 'اختبار الإشعار', 'team/mine')""")
    key = call_fn(admin, "push-send", method="GET")
    check("push-send GET: gives the public key for subscribing", key["status"] == 200 and len(unb64u(key["body"]["key"])) == 65, str(key))
    r = call_fn(admin, "push-send", {})
    check("push-send POST: sent to the phone, the dead one dropped", r["status"] == 200 and r["body"].get("sent") == 1 and r["body"].get("dead") == 1, str(r))
    pushes = [c for c in calls("push") if c["path"] == "/push/phone"]
    ok = len(pushes) == 1
    if ok:
        c = pushes[0]; h = c["headers"]; body = bytes.fromhex(c["body_hex"])
        check("push: aes128gcm with a TTL", h.get("content-encoding") == "aes128gcm" and int(h.get("ttl", "0")) > 0, str(h))
        # VAPID (RFC 8292): a JWT for this push service, signed by the key the site hands out
        t = h["authorization"].split("t=")[1].split(",")[0]; k = h["authorization"].split("k=")[1].strip()
        head, claims, sig = t.split(".")
        cl = json.loads(unb64u(claims)); raw = unb64u(sig)
        pub = ec.EllipticCurvePublicKey.from_encoded_point(ec.SECP256R1(), unb64u(k))
        try:
            pub.verify(encode_dss_signature(int.from_bytes(raw[:32], "big"), int.from_bytes(raw[32:], "big")), f"{head}.{claims}".encode(), ec.ECDSA(hashes.SHA256()))
            sig_ok = True
        except Exception:
            sig_ok = False
        check("push: VAPID signed with the site's key, for this push service", sig_ok and k == key["body"]["key"] and cl["aud"] == FAKES, str(cl))
        # decrypt like a phone (RFC 8291)
        salt, rs, idlen = body[:16], int.from_bytes(body[16:20], "big"), body[20]
        as_pub = body[21:21 + idlen]; ct = body[21 + idlen:]
        shared = ua.exchange(ec.ECDH(), ec.EllipticCurvePublicKey.from_encoded_point(ec.SECP256R1(), as_pub))
        ikm = HKDF(hashes.SHA256(), 32, secret, b"WebPush: info\x00" + ua_pub + as_pub).derive(shared)
        cek = HKDF(hashes.SHA256(), 16, salt, b"Content-Encoding: aes128gcm\x00").derive(ikm)
        nonce = HKDF(hashes.SHA256(), 12, salt, b"Content-Encoding: nonce\x00").derive(ikm)
        plain = AESGCM(cek).decrypt(nonce, ct, None).rstrip(b"\x00")
        msg = json.loads(plain[:-1]) if plain.endswith(b"\x02") else None
        check("push: the phone decrypts the notification", msg is not None and msg.get("title") == "بند عاجل" and msg.get("link") == "team/mine", repr(plain[:120]))
    else:
        check("push: reached the phone", False, str(calls("push")))
    check("push-send: the notification is marked as pushed", sql("select pushed_at is not null from public.notifications where key = 'e2e:1'") == "t")
    check("push-send: the dead phone is removed, the live one marked ok",
          sql("select string_agg(endpoint || ':' || (last_ok_at is not null), ',') from public.push_subscriptions") == f"{FAKES}/push/phone:true")
    r = call_fn(admin, "push-send", {})
    check("push-send: nothing is sent twice", r["body"].get("sent") == 0 and len([c for c in calls("push") if c["path"] == "/push/phone"]) == 1, str(r))
    r = call_fn(admin, "push-send", {}, auth=False)
    check("push-send POST without a login → 401", r["status"] == 401, str(r))
    b.close()

print(f"\n{len(passed)} passed, {len(failures)} failed")
sys.exit(1 if failures else 0)
