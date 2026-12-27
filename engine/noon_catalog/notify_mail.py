"""Notification e-mails (0051). Runs every 15 minutes in work hours (and hourly outside them) from GitHub Actions.

Each run:
  1. notify_tick(): the database re-checks deadlines, stale queues, money alerts, closes what is done, and returns the
     instant notifications to e-mail now (one e-mail per person). Sent ones are marked so they never go twice.
  2. The first run at or after 9:00 Cairo (Saturday–Thursday): the morning summary, once a day (notify_digest()).
  3. The first run at or after 9:00 Cairo on Saturday: the managers' weekly team report (notify_weekly()).

E-mail goes through SMTP (secrets SMTP_HOST, SMTP_PORT, SMTP_USER, SMTP_PASSWORD, SMTP_FROM). Without them nothing is
sent and nothing is marked, so the e-mails go out once SMTP is set (the bell in the site works either way).
The repository is public: this script prints counts only — never addresses, names or contents.
"""
from __future__ import annotations

import html
import json
import os
import smtplib
import ssl
import sys
from datetime import datetime
from email.message import EmailMessage
from zoneinfo import ZoneInfo

from . import config, db

CAIRO = ZoneInfo("Africa/Cairo")
SITE = os.environ.get("SITE_URL", "").strip() or "https://noon-smart-cost-catalog.pages.dev"


def _link(route: str | None) -> str:
    return f"{SITE.rstrip('/')}/#/{route}" if route else SITE


def _page(title: str, blocks: list[str]) -> str:
    body = "".join(blocks)
    return f"""<!doctype html><html lang="ar" dir="rtl"><body style="margin:0;background:#f4f5f7;font-family:Tahoma,Arial,sans-serif;color:#262626">
<div style="max-width:620px;margin:0 auto;padding:20px">
<div style="background:#262626;color:#fff;padding:14px 18px;border-radius:10px 10px 0 0">
<span style="background:#feee00;color:#262626;font-weight:bold;padding:2px 8px;border-radius:4px">N</span>
<span style="margin-right:8px;font-weight:bold">{html.escape(title)}</span></div>
<div style="background:#fff;padding:18px;border-radius:0 0 10px 10px;line-height:1.8">{body}
<p style="margin-top:22px"><a href="{_link('team/mine')}" style="background:#feee00;color:#262626;text-decoration:none;font-weight:bold;padding:8px 16px;border-radius:6px">افتح الموقع</a></p>
<p style="color:#8a8f98;font-size:12px;margin-top:18px">تقدر تكتم أي نوع إشعار من الإعدادات ← الإشعارات.</p>
</div></div></body></html>"""


def _instant_html(items: list[dict]) -> str:
    rows = []
    for it in items:
        rows.append(
            f'<div style="border-right:3px solid #feee00;padding:6px 10px;margin:8px 0;background:#fafafa">'
            f'<a href="{_link(it.get("link"))}" style="color:#3866df;font-weight:bold;text-decoration:none">{html.escape(it["title"])}</a>'
            + (f'<div style="color:#555;font-size:14px">{html.escape(it["body"])}</div>' if it.get("body") else "")
            + "</div>")
    return "".join(rows)


def _sections_html(sections: list[dict]) -> str:
    out = []
    for s in sections:
        lines = "".join(f"<li>{html.escape(str(x))}</li>" for x in s.get("lines", [])[:15])
        more = len(s.get("lines", [])) - 15
        if more > 0:
            lines += f'<li style="color:#8a8f98">و{more} كمان</li>'
        head = html.escape(s["title"])
        if s.get("link"):
            head = f'<a href="{_link(s["link"])}" style="color:#262626;text-decoration:none">{head}</a>'
        out.append(f'<h3 style="margin:16px 0 6px;font-size:16px">{head}</h3><ul style="margin:0;padding-right:20px">{lines}</ul>')
    return "".join(out)


_INVISIBLE = dict.fromkeys(map(ord, "\u200b\u200c\u200d\u200e\u200f\u202a\u202b\u202c\u202d\u202e\u2066\u2067\u2068\u2069\ufeff\u00a0"))


def _env(name: str, default: str = "") -> str:
    """A secret as typed, minus invisible direction marks that come along when copying from an Arabic page."""
    return os.environ.get(name, default).translate(_INVISIBLE).strip()


class Mailer:
    def __init__(self) -> None:
        self.host = _env("SMTP_HOST").removeprefix("smtp://").removeprefix("smtps://").rstrip("/")
        self.port = int("".join(ch for ch in _env("SMTP_PORT", "587") if ch.isdigit()) or 587)
        self.user = _env("SMTP_USER")
        self.password = _env("SMTP_PASSWORD")
        self.sender = _env("SMTP_FROM") or self.user
        self.smtp: smtplib.SMTP | None = None

    @property
    def ready(self) -> bool:
        if os.environ.get("NOTIFY_EMAIL_OFF") == "1":   # e-mails paused by the owner: the bell still works
            return False
        return bool(self.host and self.user and self.password and self.sender)

    def __enter__(self) -> "Mailer":
        if self.ready:
            ctx = ssl.create_default_context()
            if self.port == 465:
                self.smtp = smtplib.SMTP_SSL(self.host, self.port, context=ctx, timeout=30)
            else:
                self.smtp = smtplib.SMTP(self.host, self.port, timeout=30)
                self.smtp.starttls(context=ctx)
            self.smtp.login(self.user, self.password)
        return self

    def __exit__(self, *exc) -> None:
        if self.smtp is not None:
            try:
                self.smtp.quit()
            except smtplib.SMTPException:
                pass

    def send(self, to: str, subject: str, html_body: str, text_body: str) -> bool:
        msg = EmailMessage()
        msg["From"] = f"كتالوج نون <{self.sender}>"
        msg["To"] = to
        msg["Subject"] = subject
        msg.set_content(text_body)
        msg.add_alternative(html_body, subtype="html")
        try:
            self.smtp.send_message(msg)
            return True
        except smtplib.SMTPException:
            return False


def _due(store: db.Store, key: str, today: str) -> bool:
    """True once per day per key (the first run that asks)."""
    row = store.conn.execute(
        "insert into public.app_settings (key, value) values (%s, to_jsonb(%s::text)) "
        "on conflict (key) do update set value = excluded.value where public.app_settings.value is distinct from excluded.value "
        "returning 1", (key, today)).fetchone()
    return row is not None


def send_test() -> int:
    """One test e-mail to every active admin, to check SMTP. Prints counts only."""
    mailer = Mailer()
    if not mailer.ready:
        print("❌ الإيميل مش متظبط: ناقص سر من SMTP_HOST / SMTP_USER / SMTP_PASSWORD / SMTP_FROM", file=sys.stderr)
        return 1
    sent = failed = 0
    try:
        with db.Store(config.database_url()) as store, mailer:
            admins = store.conn.execute(
                "select email, coalesce(nullif(full_name, ''), email) from public.profiles where role = 'admin' and active").fetchall()
            for email, name in admins:
                body = _page("تجربة الإيميل", [f"<p>أهلًا {html.escape(name)}، لو الرسالة دي وصلتك يبقى إيميل الإشعارات شغال.</p>"])
                if mailer.send(email, "تجربة إيميل الإشعارات — كتالوج تكاليف نون", body, "لو الرسالة دي وصلتك يبقى إيميل الإشعارات شغال."):
                    sent += 1
                else:
                    failed += 1
    except (config.ConfigError, db.DatabaseError) as exc:
        print(f"❌ {exc}", file=sys.stderr)
        return 1
    except smtplib.SMTPAuthenticationError:
        print("❌ الإيميل: السيرفر رفض اليوزر أو الباسورد (SMTP_USER / SMTP_PASSWORD)", file=sys.stderr)
        return 1
    except (smtplib.SMTPException, OSError) as exc:
        print(f"❌ الإيميل: {type(exc).__name__}: {str(exc)[:160]}", file=sys.stderr)
        return 1
    print(f"✅ تجربة الإيميل: اتبعت {sent}" + (f"، وفشل {failed}" if failed else ""))
    return 0 if sent and not failed else 1


def main() -> int:
    if os.environ.get("NOTIFY_TEST") == "1":
        return send_test()
    now = datetime.now(CAIRO)
    today = now.date().isoformat()
    workday = now.weekday() != 4           # Friday off (Monday = 0)
    sent = failed = 0
    mailer = Mailer()
    try:
        with db.Store(config.database_url()) as store, mailer:
            # HR's morning summary: the fingerprint PC sends it at the hour; this covers a day its connection is down
            try:
                with store.conn.transaction():
                    store.conn.execute("select app_private.hr_daily_alerts()")
            except Exception as e:  # noqa: BLE001 - the other notifications must still go out
                print(f"hr summary failed: {type(e).__name__}")
            tick = store._one("select public.notify_tick()") or []
            batches: list[tuple[str, str, str, str, list[int]]] = []
            for p in tick:
                items = p["items"]
                subject = items[0]["title"] if len(items) == 1 else f"{len(items)} إشعارات جديدة — كتالوج نون"
                text = "\n".join(f"- {i['title']}" + (f": {i['body']}" if i.get("body") else "") for i in items)
                batches.append((p["email"], subject, _page("إشعارات جديدة", [_instant_html(items)]), text, p["ids"]))

            if workday and now.hour >= 9 and _due(store, "notify_last_digest", today):
                for p in store._one("select public.notify_digest()") or []:
                    secs = p["sections"]
                    text = "\n\n".join(s["title"] + "\n" + "\n".join(f"- {x}" for x in s["lines"]) for s in secs)
                    batches.append((p["email"], f"ملخص الصبح — {today}",
                                    _page(f"صباح الخير يا {p['name']}", [_sections_html(secs)]), text, p["ids"]))
                if now.weekday() == 5 and _due(store, "notify_last_weekly", today):   # Saturday
                    for p in store._one("select public.notify_weekly()") or []:
                        secs = p["sections"]
                        text = "\n\n".join(s["title"] + "\n" + "\n".join(f"- {x}" for x in s["lines"]) for s in secs)
                        batches.append((p["email"], "تقرير الفريق الأسبوعي", _page("الفريق الأسبوع ده", [_sections_html(secs)]), text, []))

            def remember(sent_n: int, failed_n: int) -> None:   # «صحة النظام» in the site reads this
                store.conn.execute(
                    "insert into public.app_settings (key, value) values ('notify_last_run', %s::jsonb) "
                    "on conflict (key) do update set value = excluded.value",
                    (json.dumps({"at": datetime.now(CAIRO).isoformat(), "smtp": mailer.ready, "sent": sent_n,
                                 "failed": failed_n, "waiting": 0 if mailer.ready else len(batches)}),))

            if not mailer.ready:
                remember(0, 0)
                print(f"ℹ️ الإيميل مش متظبط (SMTP) — {len(batches)} إيميل مستنيين، ولا حاجة اتعلّمت إنها اتبعتت.")
                if any(b[4] for b in batches):
                    # the digest was claimed for today but not sent: let the next run (after SMTP is set) try again
                    store.conn.execute("delete from public.app_settings where key in ('notify_last_digest', 'notify_last_weekly') "
                                       "and value = to_jsonb(%s::text)", (today,))
                return 0
            done: list[int] = []
            for to, subject, html_body, text, ids in batches:
                if mailer.send(to, subject, html_body, text):
                    sent += 1
                    done.extend(ids)
                else:
                    failed += 1
            if done:
                store._one("select public.notify_mark_emailed(%s::bigint[])", (done,))
            remember(sent, failed)
    except (config.ConfigError, db.DatabaseError) as exc:
        print(f"❌ {exc}", file=sys.stderr)
        return 1
    except (smtplib.SMTPException, OSError) as exc:
        print(f"❌ الإيميل: {type(exc).__name__}", file=sys.stderr)
        return 1
    print(f"✅ الإشعارات: اتبعت {sent} إيميل" + (f"، وفشل {failed}" if failed else ""))
    return 0 if not failed else 1


if __name__ == "__main__":
    sys.exit(main())
