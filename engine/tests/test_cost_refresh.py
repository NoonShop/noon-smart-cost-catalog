"""Cost refresh — runs the real engine against a real PostgreSQL database built from db/migrations,
with an in-memory Odoo. Skipped when NOON_TEST_PG (admin connection URL) is not set."""
from __future__ import annotations

import copy
import json
import os
import pathlib
import uuid

import pytest

psycopg = pytest.importorskip("psycopg")

from noon_catalog import cost_refresh as cr          # noqa: E402
from noon_catalog.db import Store                     # noqa: E402
from noon_catalog.odoo_client import READ_ONLY_METHODS  # noqa: E402

ROOT = pathlib.Path(__file__).resolve().parents[2]
ADMIN = os.environ.get("NOON_TEST_PG")
pytestmark = pytest.mark.skipif(not ADMIN, reason="NOON_TEST_PG not set")

MAPPING = {
    "approved": True,
    "fields": {
        "order_buyers": {"model": "purchase.order", "name": "buyer_ids", "type": "many2many"},
        "order_date": {"model": "purchase.order", "name": "date_approve", "type": "datetime"},
        "order_name": {"model": "purchase.order", "name": "name", "type": "char"},
        "order_currency": {"model": "purchase.order", "name": "currency_id", "type": "many2one"},
        "line_order": {"model": "purchase.order.line", "name": "order_id", "type": "many2one"},
        "line_product": {"model": "purchase.order.line", "name": "product_id", "type": "many2one"},
        "line_price": {"model": "purchase.order.line", "name": "price_unit", "type": "float"},
        "line_uom": {"model": "purchase.order.line", "name": "product_uom", "type": "many2one"},
        "line_display_type": {"model": "purchase.order.line", "name": "display_type", "type": "selection"},
        "product_barcode": {"model": "product.product", "name": "barcode", "type": "char"},
        "order_vendor": {"model": "purchase.order", "name": "partner_id", "type": "many2one"},
        "line_qty": {"model": "purchase.order.line", "name": "product_qty", "type": "float"},
    },
}


# ------------------------------------------------------------------------------------------ fake Odoo
def T(t):
    return {"type": t}


SCHEMA = {
    "purchase.order": {"name": T("char"), "buyer_ids": T("many2many"), "user_id": T("many2one"),
                       "date_approve": T("datetime"), "currency_id": T("many2one"), "partner_id": T("many2one")},
    "purchase.order.line": {"order_id": T("many2one"), "product_id": T("many2one"), "price_unit": T("float"),
                            "product_uom": T("many2one"), "display_type": T("selection"), "product_qty": T("float")},
    "product.product": {"barcode": T("char"), "display_name": T("char"), "active": T("boolean")},
    "res.users": {"name": T("char"), "active": T("boolean")},
}
SAR, USD, UNITS, CARTON = [1, "SAR"], [2, "USD"], [1, "Units"], [2, "Carton"]
OUT = 99   # a buyer outside the Noon team

USERS = [
    {"id": 25, "name": "عبدالله الوراقي"}, {"id": 27, "name": "اسلام ثروت"}, {"id": OUT, "name": "Outsider"},
    {"id": 30, "name": "حسين شوقى", "active": False},                       # new member, archived user, ى/ي
    {"id": 31, "name": "احمد التراس"}, {"id": 32, "name": "أحمد التراس"},    # two users → never guessed
]
PRODUCTS = [
    {"id": 1, "barcode": "111", "display_name": "Shampoo"}, {"id": 2, "barcode": "222", "display_name": "Soap"},
    {"id": 3, "barcode": "333", "display_name": "Cream"}, {"id": 5, "barcode": "555", "display_name": "Dup A"},
    {"id": 6, "barcode": "555", "display_name": "Dup B"}, {"id": 7, "barcode": "777", "display_name": "Outsider only"},
    {"id": 8, "barcode": "888", "display_name": "USD item"},
    {"id": 9, "barcode": "999", "display_name": "Archived", "active": False},
    {"id": 10, "barcode": "1010", "display_name": "Hussein item"},
    {"id": 11, "barcode": "1111", "display_name": "Outsider bulk"},
    {"id": 12, "barcode": "1212", "display_name": "Old buy only"},
    {"id": 13, "barcode": "06281300", "display_name": "Leading zero in Odoo"},   # the site has 6281300
    {"id": 14, "barcode": "7700001", "display_name": "Twin 1"}, {"id": 15, "barcode": "7700002", "display_name": "Twin 2"},
]
PARTNERS = [{"id": 501, "name": "مورد الشامبو"}, {"id": 502, "name": "Bulk Vendor LLC"}]
ORDERS = [
    {"id": 10, "name": "P10", "buyer_ids": [25], "date_approve": "2026-09-01 08:00:00", "currency_id": SAR},
    {"id": 11, "name": "P11", "buyer_ids": [25, OUT], "date_approve": "2026-10-01 08:00:00", "currency_id": SAR, "partner_id": 501},
    {"id": 12, "name": "P12", "buyer_ids": [OUT], "date_approve": "2026-11-01 08:00:00", "currency_id": SAR},
    {"id": 13, "name": "P13", "buyer_ids": [25], "date_approve": False, "currency_id": SAR},          # RFQ
    {"id": 14, "name": "P14", "buyer_ids": [27], "date_approve": "2026-10-10 08:00:00", "currency_id": SAR},
    {"id": 15, "name": "P15", "buyer_ids": [27], "date_approve": "2026-10-11 08:00:00", "currency_id": SAR},
    {"id": 16, "name": "P16", "buyer_ids": [OUT], "date_approve": "2026-10-12 08:00:00", "currency_id": SAR},
    {"id": 17, "name": "P17", "buyer_ids": [25], "date_approve": "2026-10-13 08:00:00", "currency_id": USD},
    {"id": 18, "name": "P18", "buyer_ids": [27], "date_approve": "2026-10-14 08:00:00", "currency_id": SAR},
    {"id": 19, "name": "P19", "buyer_ids": [30], "date_approve": "2026-10-15 08:00:00", "currency_id": SAR},
    {"id": 21, "name": "P21", "buyer_ids": [OUT], "date_approve": "2026-09-05 08:00:00", "currency_id": SAR, "partner_id": 502},
    {"id": 22, "name": "P22", "buyer_ids": [OUT], "date_approve": "2026-11-05 08:00:00", "currency_id": SAR, "partner_id": 501},
]
LINES = [
    {"id": 100, "order_id": 10, "product_id": 1, "price_unit": 10.0, "product_uom": UNITS, "product_qty": 100},  # > 3 months
    {"id": 110, "order_id": 11, "product_id": 1, "price_unit": 12.0, "product_uom": UNITS, "product_qty": 30},
    {"id": 120, "order_id": 12, "product_id": 1, "price_unit": 15.0, "product_uom": UNITS, "product_qty": 10},   # small: left out
    {"id": 130, "order_id": 13, "product_id": 1, "price_unit": 1.0, "product_uom": UNITS, "product_qty": 500},   # not confirmed
    {"id": 131, "order_id": 13, "product_id": False, "price_unit": 0.0, "product_uom": False, "display_type": "line_section"},
    {"id": 140, "order_id": 14, "product_id": 2, "price_unit": 5.0, "product_uom": UNITS, "product_qty": 30},
    {"id": 141, "order_id": 14, "product_id": 2, "price_unit": 6.0, "product_uom": UNITS, "product_qty": 90},    # weighted
    {"id": 150, "order_id": 15, "product_id": 3, "price_unit": 8.0, "product_uom": UNITS, "product_qty": 25},
    {"id": 151, "order_id": 15, "product_id": 3, "price_unit": 8.0, "product_uom": UNITS, "product_qty": 25},
    {"id": 160, "order_id": 16, "product_id": 7, "price_unit": 3.0, "product_uom": UNITS, "product_qty": 2},     # small, but all there is
    {"id": 170, "order_id": 17, "product_id": 8, "price_unit": 2.0, "product_uom": UNITS, "product_qty": 40},
    {"id": 180, "order_id": 18, "product_id": 9, "price_unit": 70.0, "product_uom": CARTON},                     # no quantity
    {"id": 190, "order_id": 19, "product_id": 10, "price_unit": 4.5, "product_uom": UNITS, "product_qty": 60},
    {"id": 210, "order_id": 21, "product_id": 11, "price_unit": 9.0, "product_uom": UNITS, "product_qty": 50},   # > 3 months
    {"id": 220, "order_id": 22, "product_id": 11, "price_unit": 7.0, "product_uom": UNITS, "product_qty": 20},   # 20: small, only recent
    {"id": 230, "order_id": 19, "product_id": 13, "price_unit": 2.5, "product_uom": UNITS, "product_qty": 40},
    {"id": 101, "order_id": 10, "product_id": 12, "price_unit": 6.0, "product_uom": UNITS, "product_qty": 40},   # only an old order
]
TODAY = __import__("datetime").date(2026, 12, 28)   # 3 months back: 2026-09-29


class FakeClient:
    """Implements the read methods the engine uses, with Odoo semantics (archived hidden by default,
    dotted paths through many2one, many2many 'in')."""

    def __init__(self, schema=None):
        self.schema = schema or SCHEMA
        self.calls = []
        self.data = {
            "res.users": copy.deepcopy(USERS), "product.product": copy.deepcopy(PRODUCTS),
            "purchase.order": copy.deepcopy(ORDERS), "purchase.order.line": copy.deepcopy(LINES),
            "res.partner": copy.deepcopy(PARTNERS),
        }
        self._by_id = {m: {r["id"]: r for r in rows} for m, rows in self.data.items()}
        self._rel = {("purchase.order.line", "order_id"): "purchase.order", ("purchase.order", "partner_id"): "res.partner"}

    def _get(self, model, rec, path):
        head, _, rest = path.partition(".")
        v = rec.get(head, True if head == "active" else False)
        if rest:
            target = self._by_id[self._rel[(model, head)]].get(v)
            return self._get(self._rel[(model, head)], target, rest) if target else False
        return v

    def _ok(self, model, rec, domain):
        for path, op, val in domain:
            v = self._get(model, rec, path)
            if op == "=" and v != val:
                return False
            if op == "!=" and v == val:
                return False
            if op == ">" and not (v or 0) > val:
                return False
            if op == "ilike" and str(val).lower() not in str(v or "").lower():
                return False
            if op == "in":
                if isinstance(v, list):
                    if not set(v) & set(val):
                        return False
                elif v not in val:
                    return False
        return True

    def fields_get(self, model):
        self.calls.append((model, "fields_get"))
        return self.schema[model]

    def call(self, model, method, **kw):
        self.calls.append((model, method))
        raise AssertionError("unexpected call")

    def search_read(self, model, domain, fields, limit=None, order=None):
        self.calls.append((model, "search_read"))
        rows = [r for r in self.data[model] if self._ok(model, r, domain)]
        if not any(d[0] == "active" for d in domain):
            rows = [r for r in rows if r.get("active", True)]
        out = []
        for r in rows:
            item = {"id": r["id"]}
            for f in fields:
                v = r.get(f, False)
                if (model, f) in self._rel and v:
                    v = [v, self._by_id[self._rel[(model, f)]][v]["name"]]
                if model == "purchase.order.line" and f == "product_id" and v:
                    v = [v, self._by_id["product.product"][v]["display_name"]]
                item[f] = v
            out.append(item)
        return out[:limit] if limit else out


# ------------------------------------------------------------------------------------------ database
@pytest.fixture()
def dsn():
    name = f"cost_it_{uuid.uuid4().hex[:8]}"
    with psycopg.connect(ADMIN + "/postgres", autocommit=True) as admin:
        admin.execute(f'create database "{name}"')
    url = f"{ADMIN}/{name}"
    with psycopg.connect(url, autocommit=True) as conn:
        conn.execute((ROOT / "db/tests/00_supabase_stub.sql").read_text())
        for f in sorted((ROOT / "db/migrations").glob("*.sql")):
            conn.execute(f.read_text())
        conn.execute("update public.app_settings set value = %s::jsonb where key = 'odoo_field_mapping'",
                     (json.dumps(MAPPING),))
        # test products come with barcodes (the site normally stores them by hand, not from Noon)
        conn.execute("update public.app_settings set value = 'true' where key = 'import_barcode_from_noon'")
        conn.execute("update public.noon_buyers set odoo_user_id = 25 where display_name_ar = 'عبدالله الوراقي'")
        conn.execute("update public.noon_buyers set odoo_user_id = 27 where display_name_ar = 'اسلام ثروت'")
        rows = [{"sku": s, "barcode": b} for s, b in [
            ("A1", "111"), ("A2", "111"), ("B", "222"), ("C", "333"), ("D", "444"), ("E", "555"),
            ("F", ""), ("G", "777"), ("H", "888"), ("I", "999"), ("J", "1010"), ("K", "1111"), ("L", "1212"),
            ("M", "6281300"), ("N", "770000")]]
        conn.execute("select public.import_noon_catalog('excel', 't.xlsx', null, '{}', %s::jsonb)",
                     (json.dumps(rows),))
    yield url
    with psycopg.connect(ADMIN + "/postgres", autocommit=True) as admin:
        admin.execute(f'drop database "{name}" with (force)')


def products(url):
    with psycopg.connect(url) as conn:
        cur = conn.execute("""select sku, match_status::text, unit_price, uom_name, final_cost, cost_source_po,
                                     cost_buyer_name, cost_order_date, odoo_product_id, review_reason,
                                     cost_vendor_name, cost_po_qty from public.products""")
        cols = [c.name for c in cur.description]
        return {r[0]: dict(zip(cols, r)) for r in cur.fetchall()}


def scalar(url, sql):
    with psycopg.connect(url) as conn:
        return conn.execute(sql).fetchone()[0]


# ------------------------------------------------------------------------------------------ tests
def test_full_refresh(dsn):
    """Owner decision 2026-12-28: average purchase price of the last 3 months, weighted by quantity, any buyer;
    lines of 20 pieces or fewer left out unless they are all there is; nothing in 3 months → latest order."""
    client = FakeClient()
    with Store(dsn) as store:
        counts = cr.run(client, store, "manual", today=TODAY)

    p = products(dsn)
    # shared barcode → two SKUs, same cost; P10 is older than 3 months, P12's 10 pieces are left out → P11 alone
    for sku in ("A1", "A2"):
        assert p[sku]["match_status"] == "matched"
        assert float(p[sku]["unit_price"]) == 12.0 and p[sku]["cost_source_po"] == "P11"
        assert p[sku]["cost_buyer_name"] == "عبدالله الوراقي، Outsider"
        assert p[sku]["cost_vendor_name"] == "مورد الشامبو" and float(p[sku]["cost_po_qty"]) == 30
        assert "طلب الشراء الوحيد في آخر 3 شهور" in p[sku]["review_reason"]
    # two lines of one order at different prices: no longer «ambiguous» — weighted (5×30 + 6×90) / 120
    assert p["B"]["match_status"] == "matched" and float(p["B"]["unit_price"]) == 5.75
    assert float(p["B"]["cost_po_qty"]) == 120 and "متوسط 2 سطر شراء" in p["B"]["review_reason"]
    assert p["C"]["match_status"] == "matched" and float(p["C"]["unit_price"]) == 8.0
    assert p["D"]["match_status"] == "barcode_not_in_odoo"
    assert p["E"]["match_status"] == "multiple_odoo_products"
    assert p["F"]["match_status"] == "no_barcode"
    # only a 2-piece order: it's the price we have
    assert p["G"]["match_status"] == "matched" and float(p["G"]["unit_price"]) == 3.0
    assert "قطعة أو أقل" in p["G"]["review_reason"]
    # the 50-piece order is older than 3 months; the 20-piece one is all the 3 months have
    assert p["K"]["match_status"] == "matched" and float(p["K"]["unit_price"]) == 7.0 and p["K"]["cost_source_po"] == "P22"
    # nothing in 3 months → the latest order, whenever it was
    assert p["L"]["match_status"] == "matched" and float(p["L"]["unit_price"]) == 6.0 and p["L"]["cost_source_po"] == "P10"
    assert "مفيش شراء في آخر 3 شهور" in p["L"]["review_reason"]
    assert p["H"]["match_status"] == "ambiguous_po_lines" and "عملة" in p["H"]["review_reason"]
    assert p["I"]["match_status"] == "matched" and p["I"]["uom_name"] == "Carton" and float(p["I"]["unit_price"]) == 70.0
    assert p["J"]["match_status"] == "matched" and p["J"]["cost_buyer_name"] == "حسين شوقى"
    assert scalar(dsn, "select public.is_review_status('matched')") is False
    assert scalar(dsn, "select note from cost_history where sku = 'B'").startswith("متوسط 2 سطر شراء")
    details = scalar(dsn, "select details from cost_run_results where sku = 'B'")
    assert details["method"] == "avg_3m" and details["lines"] == 2

    # Odoo's own search (2026-12-30): one product whose barcode contains ours → taken; two → nothing chosen
    assert p["M"]["match_status"] == "matched" and float(p["M"]["unit_price"]) == 2.5, p["M"]
    assert "06281300" in p["M"]["review_reason"] and "صنف واحد بس" in p["M"]["review_reason"]
    assert p["N"]["match_status"] == "multiple_odoo_products" and "مش هيتعتمد" in p["N"]["review_reason"]
    near = scalar(dsn, "select details from cost_run_results where sku = 'N'")
    assert sorted(c["barcode"] for c in near["candidates"]) == ["7700001", "7700002"]
    assert p["D"]["match_status"] == "barcode_not_in_odoo"     # nothing contains it at all

    assert counts["total"] == 15 and counts["cost_updated"] == 10 and counts["review"] == 5
    assert scalar(dsn, "select count(*) from cost_history where change_type = 'odoo_refresh'") == 10
    multi = scalar(dsn, "select details from cost_run_results where sku = 'E'")
    assert len(multi["candidates"]) == 2
    assert all(m in READ_ONLY_METHODS for _, m in client.calls)

    # second run, nothing new in Odoo → no new history rows, costs unchanged
    with Store(dsn) as store:
        counts2 = cr.run(client, store, "scheduled", today=TODAY)
    assert counts2["cost_unchanged"] == 10 and counts2["cost_updated"] == 0
    assert scalar(dsn, "select count(*) from cost_history where change_type = 'odoo_refresh'") == 10

    # a newer order arrives at another price → the average moves and is logged
    client.data["purchase.order"].append({"id": 20, "name": "P20", "buyer_ids": [27], "date_approve": "2026-11-20 08:00:00", "currency_id": SAR})
    client.data["purchase.order.line"].append({"id": 200, "order_id": 20, "product_id": 3, "price_unit": 10.0, "product_uom": UNITS, "product_qty": 50})
    client._by_id = {m: {r["id"]: r for r in rows} for m, rows in client.data.items()}
    with Store(dsn) as store:
        counts3 = cr.run(client, store, "scheduled", today=TODAY)
    assert counts3["cost_updated"] == 1
    c = products(dsn)["C"]
    assert c["cost_source_po"] == "P20" and float(c["unit_price"]) == 9.0    # (8×25 + 8×25 + 10×50) / 100


def test_average_keeps_the_latest_unit_and_riyal():
    mp = cr.Mapping(MAPPING)
    team = cr.Team(ids=set(), names={}, all_users={25: "عبدالله"})
    orders = {1: {"id": 1, "name": "PA", "buyer_ids": [25], "date_approve": "2026-12-01 08:00:00", "currency_id": SAR},
              2: {"id": 2, "name": "PB", "buyer_ids": [25], "date_approve": "2026-12-10 08:00:00", "currency_id": SAR},
              3: {"id": 3, "name": "PC", "buyer_ids": [25], "date_approve": "2026-12-12 08:00:00", "currency_id": USD}}
    lines = [{"id": 1, "order_id": [1, "PA"], "price_unit": 10.0, "product_uom": UNITS, "product_qty": 30},
             {"id": 2, "order_id": [2, "PB"], "price_unit": 120.0, "product_uom": CARTON, "product_qty": 30},
             {"id": 3, "order_id": [3, "PC"], "price_unit": 1.0, "product_uom": CARTON, "product_qty": 999}]
    out = cr.analyze_product(lines, orders, team, mp, 20, TODAY)
    # the USD order is left out; the latest riyal line is a carton → only carton lines are averaged
    assert out.status == "matched" and out.unit_price == 120.0 and out.uom == "Carton" and out.po_name == "PB"
    assert "بوحدة غير" in out.reason
    assert cr.analyze_product([], {}, team, mp, 20, TODAY).status == "no_team_po"


def test_refresh_stops_when_odoo_structure_changed(dsn):
    schema = copy.deepcopy(SCHEMA)
    del schema["purchase.order"]["buyer_ids"]
    with Store(dsn) as store, pytest.raises(cr.MappingError, match="buyer_ids"):
        cr.run(FakeClient(schema), store, "scheduled")
    assert scalar(dsn, "select status::text from cost_runs order by id desc limit 1") == "failed"
    assert scalar(dsn, "select count(*) from cost_history") == 0
    assert scalar(dsn, "select count(*) from products where match_status <> 'not_checked' and match_status <> 'no_barcode'") == 0


def test_refresh_refuses_unapproved_mapping(dsn):
    with psycopg.connect(dsn, autocommit=True) as conn:
        conn.execute("update app_settings set value = jsonb_set(value, '{approved}', 'false') where key = 'odoo_field_mapping'")
    with Store(dsn) as store, pytest.raises(cr.MappingError, match="غير معتمد"):
        cr.run(FakeClient(), store, "scheduled")
    assert scalar(dsn, "select count(*) from cost_runs") == 0


def test_single_product_sync_from_website_request(dsn):
    # The web button records a request for one SKU (typed in lower case); the run claims it and checks only that SKU.
    with psycopg.connect(dsn, autocommit=True) as conn:
        conn.execute("insert into sync_requests (requested_by, status, target_sku) "
                     "values ('00000000-0000-0000-0000-000000000001', 'dispatched', 'C')")
    client = FakeClient()
    with Store(dsn) as store:
        req = store.claim_sync_request()
        assert req["sku"] == "C"
        counts = cr.run(client, store, "manual", "c", req["id"], today=TODAY)
        assert store.claim_sync_request() is None, "a request is used by one run only"
    assert counts["total"] == 1 and counts["cost_updated"] == 1
    p = products(dsn)
    assert p["C"]["match_status"] == "matched" and float(p["C"]["unit_price"]) == 8.0
    assert p["A1"]["match_status"] == "not_checked", "other products untouched"
    assert scalar(dsn, "select scope_sku from cost_runs order by id desc limit 1") == "C"
    assert scalar(dsn, "select sync_request_id is not null from cost_runs order by id desc limit 1")

    # a product without a barcode gets its barcode typed in, then a single sync finds its cost
    with psycopg.connect(dsn, autocommit=True) as conn:
        conn.execute("update products set barcode = '333' where sku = 'F'")
    with Store(dsn) as store:
        cr.run(client, store, "manual", "F", today=TODAY)
    assert products(dsn)["F"]["match_status"] == "matched"

    # whole-catalog request (no target) → full run
    with psycopg.connect(dsn, autocommit=True) as conn:
        conn.execute("insert into sync_requests (requested_by, status) values ('00000000-0000-0000-0000-000000000001', 'dispatched')")
    with Store(dsn) as store:
        req = store.claim_sync_request()
        assert req["sku"] is None
        counts = cr.run(client, store, "manual", req["sku"], req["id"], today=TODAY)
    assert counts["total"] == 15
