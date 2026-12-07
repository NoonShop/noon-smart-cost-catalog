"""One product updated from (a fake) Noon now: only that product is asked; the daily sync is never blocked."""
from __future__ import annotations

import json

import pytest

psycopg = pytest.importorskip("psycopg")

from noon_catalog import noon_product as npr  # noqa: E402
from noon_catalog import noon_sync as ns  # noqa: E402
from tests.test_noon_sync import ADMIN, TODAY, FakeClient, dsn, one  # noqa: E402,F401

pytestmark = pytest.mark.skipif(not ADMIN, reason="NOON_TEST_PG not set")


def test_one_product_only(dsn):  # noqa: F811
    with psycopg.connect(dsn, autocommit=True) as conn:
        conn.execute("select public.import_noon_catalog('excel', 'p.xlsx', null, '{}', %s::jsonb)",
                     (json.dumps([{"sku": "NA", "partner_sku": "P-A"}, {"sku": "NNEW", "partner_sku": "P-NEW"},
                                  {"sku": "NX", "partner_sku": "P-X"}]),))
    fake = FakeClient()
    with psycopg.connect(dsn) as conn:
        # a daily sync is running at the same time: the product update still goes, and does not block it
        daily = conn.execute("select public.start_noon_sync('scheduled')").fetchone()[0]
        conn.commit()
        r = npr.sync_product(fake, ns.NoonStore(conn), "nnew", today=TODAY)
    assert r["status"] == "completed" and r["sku"] == "NNEW", r
    assert [c for c in fake.calls if c[0] == "offers"] == [("offers", "P-NEW")], fake.calls   # nothing else asked
    assert r["listing"][0] is False and "Brand restricted" in r["listing"][3], r
    assert one(dsn, "select count(*) from noon_listing_status") == 1
    assert one(dsn, f"select status::text || '/' || trigger || '/' || scope_sku from noon_sync_runs where id = {r['run_id']}") \
        == "completed/product/NNEW"
    assert one(dsn, f"select status::text from noon_sync_runs where id = {daily}") == "running"   # not cut
    assert "مش Live" in npr.render_summary(r)

    # the daily sync is not blocked by a product run that is still running
    with psycopg.connect(dsn) as conn:
        conn.execute("select public.finish_noon_sync(%s, 'completed'::public.run_status, '{}'::jsonb, '[]'::jsonb, null)", (daily,))
        conn.execute("select public.start_noon_product_sync('NA')")
        assert conn.execute("select public.start_noon_sync('scheduled')").fetchone()[0] > 0


def test_product_without_partner_sku_or_unknown(dsn):  # noqa: F811
    with psycopg.connect(dsn) as conn:
        r = npr.sync_product(FakeClient(), ns.NoonStore(conn), "A1", today=TODAY)   # A1 has no Partner SKU
        assert r["status"] == "failed" and "Partner SKU" in r["error"], r
        with pytest.raises(npr.ProductError, match="مش موجود"):
            npr.sync_product(FakeClient(), ns.NoonStore(conn), "NOPE", today=TODAY)
