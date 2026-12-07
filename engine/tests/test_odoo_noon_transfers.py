"""Transfers showroom ↔ Noon Shop Store from (a fake) Odoo into a real PostgreSQL. Skipped without NOON_TEST_PG."""
from __future__ import annotations

import json

import pytest

psycopg = pytest.importorskip("psycopg")

from noon_catalog import noon_sync as ns  # noqa: E402
from noon_catalog import odoo_noon_transfers as ot  # noqa: E402
from noon_catalog.odoo_client import READ_ONLY_METHODS, OdooClient, OdooConfig  # noqa: E402
from tests.fake_odoo import DATA, FakeOdoo  # noqa: E402
from tests.test_noon_sync import ADMIN, dsn, one  # noqa: E402,F401

pytestmark = pytest.mark.skipif(not ADMIN, reason="NOON_TEST_PG not set")


@pytest.fixture()
def odoo(monkeypatch):
    monkeypatch.setattr(ot, "SHOWROOM", "SR/صالة العرض")
    monkeypatch.setattr(ot, "NOON_SHOP", "NOON/نون شوب استور")
    fake = FakeOdoo()
    client = OdooClient(OdooConfig("https://x.odoo.com", "prod", "api@x", "secret-key"), session=fake).connect()
    return client, fake


def test_transfers_read_and_movement(dsn, odoo, monkeypatch):  # noqa: F811
    client, fake = odoo
    # the move back from Noon (picking 504) and a move to another place
    monkeypatch.setitem(DATA, "stock.move", DATA["stock.move"] + [
        {"id": 903, "picking_id": [504, "NOON/INT/001"], "product_id": [101, "Soap"], "product_uom_qty": 2, "quantity": 2,
         "product_uom": [1, "Units"], "state": "done", "date": "2026-10-01 10:00:00",
         "location_id": [30, "NOON"], "location_dest_id": [20, "SR"]},
        {"id": 904, "picking_id": [503, "SR/INT/003"], "product_id": [100, "Shampoo"], "product_uom_qty": 7,
         "quantity": 0, "product_uom": [1, "Units"], "state": "assigned", "date": "2026-11-25 10:00:00",
         "location_id": [20, "SR"], "location_dest_id": [30, "NOON"]},
        # stock that appeared in the Noon store by an inventory adjustment counts as inbound (source 'adjustment')
        {"id": 905, "picking_id": False, "product_id": [100, "Shampoo"], "product_uom_qty": 4, "quantity": 4,
         "product_uom": [1, "Units"], "state": "done", "date": "2026-11-10 10:00:00",
         "location_id": [50, "Virtual Locations/Inventory adjustment"], "location_dest_id": [30, "NOON"]},
        # an adjustment that takes stock OUT of the Noon store is not read
        {"id": 906, "picking_id": False, "product_id": [100, "Shampoo"], "product_uom_qty": 1, "quantity": 1,
         "product_uom": [1, "Units"], "state": "done", "date": "2026-11-11 10:00:00",
         "location_id": [30, "NOON"], "location_dest_id": [50, "Virtual Locations/Inventory adjustment"]},
    ])
    monkeypatch.setitem(DATA, "stock.location", DATA["stock.location"] + [
        {"id": 50, "name": "Inventory adjustment", "complete_name": "Virtual Locations/Inventory adjustment",
         "usage": "inventory"}])
    with psycopg.connect(dsn, autocommit=True) as conn:
        conn.execute("select public.import_noon_catalog('excel', 'b.xlsx', null, '{}', %s::jsonb)",
                     (json.dumps([{"sku": "A1", "barcode": "6281"}]),))
        conn.execute("insert into noon_daily_stock (sku, day, qty) values ('A1', '2026-11-30', 6)")
        conn.execute("insert into noon_daily_sales (sku, day, gross_units) values ('A1', '2026-11-29', 2)")

    with psycopg.connect(dsn) as conn:
        store = ns.NoonStore(conn)
        res = ot.sync_transfers(client, store)
        assert res["since"] == "all" and res["in"] == 2 and res["out"] == 1, res     # not-done move left out
        assert res["adjustments"] == 1, res
        assert res["without_barcode"] == 1                                            # product 103 has none
        n = store.call("select public.refresh_movement()")
        conn.commit()
    assert n >= 1
    rows = {r[0]: r[1:] for r in psycopg.connect(dsn).execute(
        "select move_id, direction, barcode, qty, done_at::text from odoo_noon_transfers order by move_id")}
    assert rows[901] == ("in", "6281", 12, "2026-11-20 10:00:00+00") and rows[903][:2] == ("out", "6282"), rows
    assert 904 not in rows and 906 not in rows
    assert one(dsn, "select source from odoo_noon_transfers where move_id = 905") == "adjustment"
    with psycopg.connect(dsn) as conn:
        m = conn.execute("select stock_qty, last_in_day::text, last_in_qty, stag_status from product_movement pm"
                         " join products p on p.id = pm.product_id where p.sku = 'A1'").fetchone()
    assert m[0] == 6 and m[1] == "2026-11-20" and m[2] == 12 and m[3] in ("good", "recent", "mild"), m

    # next run: only the last days again; the same moves are updated, not added
    with psycopg.connect(dsn) as conn:
        res2 = ot.sync_transfers(client, ns.NoonStore(conn))
    assert res2["since"].startswith("2026-11-17"), res2
    assert one(dsn, "select count(*) from odoo_noon_transfers") == 4
    assert all(m in READ_ONLY_METHODS for _, m in fake.calls)


def test_wrong_location_name_says_so(dsn, odoo, monkeypatch):  # noqa: F811
    client, _ = odoo
    monkeypatch.setattr(ot, "NOON_SHOP", "WH2/مستودع غلط")
    with psycopg.connect(dsn) as conn, pytest.raises(ot.TransfersError, match="مش موجود في Odoo"):
        ot.sync_transfers(client, ns.NoonStore(conn))
