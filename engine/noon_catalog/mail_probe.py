"""Read-only mail check (2026-12-19): why sign-in e-mails don't arrive.

1. Sends one test e-mail to each active admin through the same SMTP account the site uses, and prints the mail server's
   replies (addresses masked).
2. Waits, then opens that account's inbox READ-ONLY over IMAP and prints the bounce notices of the last 2 days:
   subject, time and the lines that say why (addresses masked). Nothing is deleted or marked as read.
"""
from __future__ import annotations

import email
import imaplib
import re
import smtplib
import ssl
import sys
import time
from email.message import EmailMessage
from email.utils import parsedate_to_datetime

from . import config, db
from .notify_mail import Mailer

MASK = re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}")


def mask(s: str) -> str:
    return MASK.sub(lambda m: "***@" + m.group(0).split("@")[1], s)


def main() -> int:
    m = Mailer()
    if not (m.host and m.user and m.password):
        print("❌ SMTP secrets missing"); return 1
    with db.Store(config.database_url()) as store:
        admins = [r[0] for r in store.conn.execute("select email from public.profiles where role = 'admin' and active").fetchall()]
    print(f"--- SMTP {m.host}:{m.port} as ***@{m.user.split('@')[-1]} → {len(admins)} admins")
    ctx = ssl.create_default_context()
    try:
        s = smtplib.SMTP_SSL(m.host, m.port, context=ctx, timeout=30) if m.port == 465 else smtplib.SMTP(m.host, m.port, timeout=30)
        if m.port != 465:
            print("EHLO:", s.ehlo()[0]); print("STARTTLS:", s.starttls(context=ctx)[0])
        print("LOGIN:", s.login(m.user, m.password)[0])
        for to in admins:
            msg = EmailMessage()
            msg["From"] = f"Noon Smart Cost Catalog <{m.sender}>"; msg["To"] = to
            msg["Subject"] = "تجربة إيميل الدخول — كتالوج تكاليف نون"
            msg.set_content("لو الرسالة دي وصلتك يبقى إيميلات الدخول ونسيت كلمة المرور شغالة.")
            refused = s.send_message(msg)
            code, reply = s.noop()
            print(f"sent to {mask(to)}: refused={mask(str(refused)) or '{}'}")
        s.quit()
    except smtplib.SMTPException as exc:
        print("❌ SMTP:", type(exc).__name__, mask(str(exc))[:300]); return 1
    print("--- waiting 90s for bounces"); time.sleep(90)
    try:
        im = imaplib.IMAP4_SSL(m.host, 993, ssl_context=ctx, timeout=30)
        im.login(m.user, m.password)
        for box in ("INBOX", "INBOX.Spam", "Spam", "Junk"):
            typ, _ = im.select(box, readonly=True)
            if typ != "OK":
                continue
            typ, data = im.search(None, "SINCE", time.strftime("%d-%b-%Y", time.gmtime(time.time() - 2 * 86400)))
            ids = data[0].split()[-40:]
            print(f"--- {box}: {len(data[0].split())} messages in 2 days")
            for i in ids:
                typ, raw = im.fetch(i, "(BODY.PEEK[])")
                msg = email.message_from_bytes(raw[0][1])
                subj = str(email.header.make_header(email.header.decode_header(msg.get("Subject", ""))))
                frm = msg.get("From", "")
                if not re.search(r"deliver|undeliver|returned|failure|failed|mailer-daemon|postmaster|بريد", subj + frm, re.I):
                    continue
                when = msg.get("Date", "")
                print(f"\n# {when} | {mask(frm)} | {mask(subj)}")
                body = ""
                for part in msg.walk():
                    if part.get_content_type() in ("text/plain", "message/delivery-status"):
                        p = part.get_payload(decode=True)
                        if p is None and part.is_multipart():
                            p = str(part.get_payload()[0]).encode() if part.get_payload() else b""
                        body += (p or b"").decode("utf-8", "replace") + "\n"
                lines = [l.strip() for l in body.splitlines()
                         if re.search(r"\b[245]\d\d\b|[245]\.\d\.\d|reason|status|diagnostic|spam|blocked|reject|SPF|DKIM|PTR|reverse|policy|unauthenticated", l, re.I)]
                for l in lines[:12]:
                    print("   ", mask(l)[:220])
        im.logout()
    except (imaplib.IMAP4.error, OSError) as exc:
        print("IMAP:", type(exc).__name__, mask(str(exc))[:200])
    return 0


if __name__ == "__main__":
    sys.exit(main())
