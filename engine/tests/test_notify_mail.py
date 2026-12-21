"""Notification e-mails (0051) against a real PostgreSQL with a fake SMTP server. Skipped without NOON_TEST_PG."""
from __future__ import annotations

from datetime import datetime

import pytest

psycopg = pytest.importorskip("psycopg")

from noon_catalog import notify_mail as nm  # noqa: E402
from tests.test_noon_sync import ADMIN, dsn, one  # noqa: E402,F401

pytestmark = pytest.mark.skipif(not ADMIN, reason="NOON_TEST_PG not set")
MGR = "00000000-0000-0000-0000-00000000aa01"


class FakeSMTP:
    sent: list = []

    def __init__(self, *a, **k): pass
    def starttls(self, **k): pass
    def login(self, u, p): pass
    def send_message(self, msg): FakeSMTP.sent.append(msg)
    def quit(self): pass


@pytest.fixture()
def world(dsn, monkeypatch):  # noqa: F811
    with psycopg.connect(dsn, autocommit=True) as conn:
        conn.execute("insert into auth.users (id, email) values (%s, 'boss@shop.test') on conflict do nothing", (MGR,))
        conn.execute("insert into public.profiles (id, email, full_name, role, active) values (%s, 'boss@shop.test', 'المدير', 'admin', true) "
                     "on conflict (id) do update set role = 'admin', active = true, email = excluded.email", (MGR,))
        conn.execute("insert into public.noon_daily_sales (sku, day, shipped_units) values ('A1', current_date - 1, 50)")
        conn.execute("insert into public.product_prices (product_id, current_price, margin_now, profit_now) "
                     "select id, 20, -0.2, -4 from public.products where sku = 'A1' "
                     "on conflict (product_id) do update set current_price = 20, margin_now = -0.2, profit_now = -4")
    monkeypatch.setenv("DATABASE_URL", dsn)
    FakeSMTP.sent = []
    return dsn


def _at(monkeypatch, y, m, d, h):
    class Fixed(datetime):
        @classmethod
        def now(cls, tz=None):
            return datetime(y, m, d, h, 5, tzinfo=tz)
    monkeypatch.setattr(nm, "datetime", Fixed)


def test_without_smtp_nothing_is_marked(world, monkeypatch, capsys):
    for k in ("SMTP_HOST", "SMTP_USER", "SMTP_PASSWORD", "SMTP_FROM"):
        monkeypatch.delenv(k, raising=False)
    _at(monkeypatch, 2026, 12, 9, 10)   # Wednesday 10:05
    assert nm.main() == 0
    out = capsys.readouterr().out
    assert "مش متظبط" in out and "boss@" not in out
    assert one(world, "select count(*) from public.notifications where code = 'biz_losing' and emailed_at is null") == 1
    assert one(world, "select count(*) from public.app_settings where key = 'notify_last_digest'") == 0, "digest not claimed"


def test_instant_then_digest_once(world, monkeypatch, capsys):
    monkeypatch.setenv("SMTP_HOST", "smtp.test"); monkeypatch.setenv("SMTP_USER", "u"); monkeypatch.setenv("SMTP_PASSWORD", "p")
    monkeypatch.setattr(nm.smtplib, "SMTP", FakeSMTP)
    _at(monkeypatch, 2026, 12, 9, 8)    # 8:05: instant only, no summary yet
    assert nm.main() == 0
    assert len(FakeSMTP.sent) == 1 and FakeSMTP.sent[0]["To"] == "boss@shop.test"
    body = FakeSMTP.sent[0].get_body(("plain",)).get_content()
    assert "بيخسر" in body and "مزامنة نون وقفت" in body, "one e-mail with every alert (no sync has run in this test db)"
    assert one(world, "select count(*) from public.notifications where code = 'biz_losing' and emailed_at is not null") == 1
    FakeSMTP.sent = []
    _at(monkeypatch, 2026, 12, 9, 9)    # 9:05: the summary, and the instant one is not sent again
    assert nm.main() == 0
    subjects = [m["Subject"] for m in FakeSMTP.sent]
    assert subjects and all(s.startswith("ملخص الصبح") for s in subjects), subjects
    FakeSMTP.sent = []
    _at(monkeypatch, 2026, 12, 9, 11)   # later the same day: no second summary
    assert nm.main() == 0
    assert not any(m["Subject"].startswith("ملخص الصبح") for m in FakeSMTP.sent)
    assert "boss@" not in capsys.readouterr().out


def test_friday_no_summary(world, monkeypatch):
    monkeypatch.setenv("SMTP_HOST", "smtp.test"); monkeypatch.setenv("SMTP_USER", "u"); monkeypatch.setenv("SMTP_PASSWORD", "p")
    monkeypatch.setattr(nm.smtplib, "SMTP", FakeSMTP)
    _at(monkeypatch, 2026, 12, 11, 10)  # Friday
    assert nm.main() == 0
    assert not any(m["Subject"].startswith("ملخص الصبح") for m in FakeSMTP.sent)
