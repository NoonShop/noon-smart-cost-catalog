"""A Noon sync for another account (NOON_ACCOUNT) writes that account's copy only; شوب is untouched (0130)."""
from __future__ import annotations

import psycopg
import pytest

from noon_catalog import db
from noon_catalog import noon_sync as ns
from tests.test_noon_sync import ADMIN, TODAY, FakeClient, dsn, one  # noqa: F401

pytestmark = pytest.mark.skipif(not ADMIN, reason="NOON_TEST_PG not set")


def test_storeco_sync_stays_in_storeco(dsn):  # noqa: F811
    shop_products = one(dsn, "select count(*) from public.products")
    shop_runs = one(dsn, "select count(*) from public.noon_sync_runs")
    with db._connect(dsn, "storeco") as conn:
        res = ns.sync(FakeClient(), ns.NoonStore(conn), today=TODAY, sleep=lambda s: None)
    assert res["status"] == "completed", res
    assert one(dsn, "select count(*) from acct_storeco.products") == 2
    assert one(dsn, "select count(*) from acct_storeco.noon_daily_sales") > 0
    assert one(dsn, "select count(*) from acct_storeco.noon_sync_runs") == 1
    # شوب: nothing changed
    assert one(dsn, "select count(*) from public.products") == shop_products
    assert one(dsn, "select count(*) from public.noon_sync_runs") == shop_runs
    assert one(dsn, "select count(*) from public.noon_daily_sales") == 0


def test_rewrite_only_account_names():
    rw = db._AccountRewrite("acct_x", "acct_x_private", {"public": {"products", "noon_orders"}, "app_private": {"page_cache"}})
    q = "select * from public.products p join public.products_extra e using (id), public.odoo_products, app_private.page_cache"
    assert rw(q) == ("select * from acct_x.products p join public.products_extra e using (id), public.odoo_products, "
                     "acct_x_private.page_cache")


def test_unknown_or_off_account(dsn):  # noqa: F811
    with pytest.raises(db.DatabaseError):
        db._connect(dsn, "nope")
    with pytest.raises(db.DatabaseError):
        db._connect(dsn, "mega")     # switched off until its key is in
    with psycopg.connect(dsn) as c:
        assert c.execute("select count(*) from public.accounts").fetchone()[0] >= 3


def test_ready_switches_on_an_account_by_its_key(dsn, monkeypatch):  # noqa: F811
    from noon_catalog import accounts
    monkeypatch.setenv("DATABASE_URL", dsn)
    monkeypatch.delenv("NOON_CREDENTIALS_JSON", raising=False)
    assert accounts.ready("shop") is True
    assert accounts.ready("mega") is False                       # no key: skipped, stays off
    assert one(dsn, "select active from public.accounts where code = 'mega'") is False
    monkeypatch.setenv("NOON_CREDENTIALS_JSON", '{"k": 1}')
    assert accounts.ready("mega") is True                        # its key is in: switched on, its copy built
    assert one(dsn, "select active from public.accounts where code = 'mega'") is True
    assert one(dsn, "select to_regclass('acct_mega.products') is not null") is True
    assert accounts.other_accounts(dsn) == ["storeco", "mega"]
    monkeypatch.setenv("NOON_ONLY_ACCOUNT", "mega")
    assert accounts.main(["list"]) == 0


def test_close_stopped_frees_the_account(dsn, monkeypatch):  # noqa: F811
    from noon_catalog import accounts
    monkeypatch.setenv("DATABASE_URL", dsn)
    with psycopg.connect(dsn) as c:
        c.execute("insert into acct_storeco.noon_sync_runs (trigger, status) values ('backfill', 'running')")
        c.execute("insert into public.noon_sync_runs (trigger, status) values ('scheduled', 'running')")
        c.commit()
    assert accounts.close_stopped("storeco") == 1
    assert one(dsn, "select count(*) from acct_storeco.noon_sync_runs where status = 'running'") == 0
    assert one(dsn, "select count(*) from public.noon_sync_runs where status = 'running'") == 1   # شوب's untouched
