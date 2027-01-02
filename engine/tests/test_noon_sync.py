"""Daily Noon sync against a real PostgreSQL (db/migrations) and an in-memory Noon. Skipped without NOON_TEST_PG."""
from __future__ import annotations

import datetime as dt
import json
from decimal import Decimal
import os
import pathlib
import uuid

import pytest

psycopg = pytest.importorskip("psycopg")

from noon_catalog import noon_sync as ns  # noqa: E402
from noon_catalog.noon_client import NoonError  # noqa: E402

ROOT = pathlib.Path(__file__).resolve().parents[2]
ADMIN = os.environ.get("NOON_TEST_PG")
pytestmark = pytest.mark.skipif(not ADMIN, reason="NOON_TEST_PG not set")
TODAY = dt.date(2026, 12, 1)


def csv(*lines: str) -> bytes:
    return ("\n".join(lines) + "\n").encode()


REPORTS = {
    "noon_catalog_catalogexport": [
        csv("psku_code,partner_sku,sku_child,noon_title,noon_brand,family_code,price,sale_price,sale_start_date,sale_end_date,active_price,is_active,noon_status,stock_fbn_net,partner_barcodes",
            "PC1,P-A,A1,Shampoo,arac,beauty,25,21.4,2026-11-30,2032-01-01,21.4,True,live,5,9999999999999",
            "PC2,P-NEW,NEW1,New item,arac,home,10,,,,10,True,live,0,8888888888888"),
        csv("psku_code,partner_sku,sku_child,noon_title,noon_brand,family_code,price,sale_price,sale_start_date,sale_end_date,active_price,is_active,noon_status,stock_fbn_net,partner_barcodes",
            "PC1,P-A,A1,Shampoo,arac,beauty,25,22,2026-11-30,2032-01-02,22,True,live,5,9999999999999"),
    ],
    "noon_catalog_reports_productviewsandsalesdata": [
        csv("Visit_Date,Partner_SKU,SKU,Your_Visitors,Total_Visitors,Gross_Units,Shipped_Units,Cancelled_Units,Revenue_Shipped,Buy_Box_Visitor_Percentage,Conversion_Visitors_Percentage",
            "2026-11-29,P-A,A1,10,10,2,2,,40,100,20", "2026-11-30,P-A,A1,8,9,1,1,,20,100,12"),
        csv("Visit_Date,Partner_SKU,SKU,Your_Visitors,Total_Visitors,Gross_Units,Shipped_Units,Cancelled_Units,Revenue_Shipped,Buy_Box_Visitor_Percentage,Conversion_Visitors_Percentage",
            "2026-12-01,P-A,A1,8,9,0,0,,0,0,0"),
    ],
    "fbn_inventory_fbninventorydetailreport": [
        csv("close_date,barcode,sku,warehouse_code,qty,volumetric_weight,size_classification",
            "2026-11-30,x,A1,W1,3,0.4,standard_parcel", "2026-11-30,x,A1,W2,2,0.4,standard_parcel"),
        csv("close_date,barcode,sku,warehouse_code,qty", "2026-12-01,x,A1,W1,4"),
    ],
    "noon_noonoms_ordersexport": [
        csv("order_nr,item_nr,sku,warehouse_code,order_placed_at,delivered_at,item_status,is_fulfilled_by_noon",
            "O1,I1,A1,W1,2026-11-29 10:00:00,,shipped,true")],
    "noon_financeweb_transactionviewreportonitemlevel": [RuntimeError("Ratelimit exceeded")] * 3,
    # the FBN ledger, one report per movement type (0142)
    "fbn_inventoryv2_ledgerdetailedview:inbound": [
        csv("transaction_date,transaction_type,reference_nr,reference_type,country_code,warehouse_code,fulfillment_type,nfsku,sku,partner_sku,partner_barcode,inventory_condition,quantity_delta,qc_fail_item_identifier",
            "2026-11-29,inbound,ASN1,asn_nr,SA,W1,supermall,X1,A1,P-A,6281000000011,SALEABLE,5,",
            "2026-11-29,inbound,ASN2,asn_nr,SA,W1,supermall,X1,A1,P-A,6281000000011,SALEABLE,3,")],
    "fbn_inventoryv2_ledgerdetailedview:customer_return": [
        csv("transaction_date,transaction_type,reference_nr,reference_type,country_code,warehouse_code,fulfillment_type,nfsku,sku,partner_sku,partner_barcode,inventory_condition,quantity_delta,qc_fail_item_identifier",
            "2026-11-30,customer_return,I1,sale_item_nr,SA,W1,supermall,X1,A1,P-A,6281000000011,SALEABLE,1,")],
}


# the not-live report: OUT1 has FBN stock now → kept; OLD1 nothing → left out; A1 is live in the live report
NOT_LIVE = [
    csv("psku_code,partner_sku,sku_child,noon_title,noon_brand,family_code,price,sale_price,sale_start_date,sale_end_date,active_price,is_active,noon_status,stock_fbn_net,partner_barcodes",
        "PC3,P-OUT,OUT1,Sensor,dexcom,health,239.5,,,,239.5,True,not_live,3,",
        "PC4,P-OLD,OLD1,Old thing,x,home,5,,,,5,False,not_live,0,",
        "PC1,P-A,A1,Shampoo,arac,beauty,25,21.4,,,21.4,True,not_live,0,")]


class FakeClient:
    def __init__(self):
        self.round = 0
        self.created = []
        self.calls = []

    def create_export(self, code, params):
        self.created.append((code, params))
        if params.get("transaction_type"):
            code += ":" + params["transaction_type"]
        if params.get("noon_status") == "not_live":
            code += ":not_live"
            if code not in REPORTS:
                raise NoonError("نون رد بخطأ 400: no such report")
        item = REPORTS[code][min(self.round, len(REPORTS[code]) - 1)]
        if isinstance(item, Exception):
            raise NoonError(f"نون رد بخطأ 400: {item}")
        return f"{code}|{len(self.created)}"

    def export_status(self, export_code):
        return {"export_status": "COMPLETE", "download_url": export_code}

    def download(self, url):
        code = url.split("|")[0]
        return REPORTS[code][min(self.round, len(REPORTS[code]) - 1)]

    # Offer API: P-A live; P-NEW not live (brand) with a content check; anything else unknown (404)
    def product_offers(self, partner_sku, slash_as_is=False):
        self.calls.append(("offers", partner_sku, slash_as_is) if slash_as_is else ("offers", partner_sku))
        if partner_sku == "629/1" and slash_as_is:  # Noon reads this "/" SKU only when the "/" is sent as is
            return {"partner_sku": "629/1", "sku": "ZS1", "offers": [
                {"country_code": "sa", "live_status": True, "is_active": True, "active_net_stock": 3,
                 "price": {"amount": 30}, "offer_issues": []}]}
        if partner_sku == "P-A":
            return {"partner_sku": "P-A", "sku": "ZA", "offers": [
                {"country_code": "ae", "live_status": False, "offer_issues": [{"reason": "UAE only"}]},
                {"country_code": "sa", "live_status": True, "is_active": True, "active_net_stock": 5,
                 "price": {"amount": 22, "currency": "SAR"}, "offer_issues": []}]}
        if partner_sku == "P-NEW":
            return {"partner_sku": "P-NEW", "sku": "ZNEW", "offers": [
                {"country_code": "sa", "live_status": False, "is_active": True, "active_net_stock": 0, "price": None,
                 "offer_issues": [{"reason": "Brand restricted", "subreason": "Approval needed", "description": "d"}]}]}
        raise NoonError("نون رد بخطأ 404 على /offer/v1/product/x: not found")

    def pricing_get(self, partner_skus):  # Pricing API: Partner SKU in the body ("/" is fine)
        self.calls.append(("pricing", tuple(partner_skus)))
        return [{"partner_sku": p, "country_code": "sa", "is_active": p != "629/3", "price": 12,
                 "status": {"status_code": "OK"}} for p in partner_skus]

    def product_content(self, sku_parent):
        self.calls.append(("content", sku_parent))
        if not sku_parent.startswith("Z"):  # Noon keeps content only for products we created
            raise NoonError("نون رد بخطأ 400 على /content/v1/product/content/get: INVALID_ARGUMENT Invalid sku_parents")
        return {"sku_parent": sku_parent, "attributes": [{"code": "product_type", "value": "hair_dryer"}],
                "images": [{"sort": 1, "issues": [{"code": "LOW_RES", "message": "too small"}]}],
                "statuses": [{"language": "LANGUAGE_EN", "overall_status": "OVERALL_STATUS_INACTIVE",
                              "content": {"completeness": "80.0%", "missing_attributes": ["size"], "invalid_attributes": []},
                              "qc": {"status": "QC_STATUS_REJECTED", "rejection_reasons": ["Wrong image"], "comment": ""},
                              "errors": [{"code": "INVALID_BRAND", "message": "brand not approved"}]}]}


@pytest.fixture()
def dsn():
    name = f"noon_sync_{uuid.uuid4().hex[:8]}"
    with psycopg.connect(ADMIN + "/postgres", autocommit=True) as admin:
        admin.execute(f'create database "{name}"')
    url = f"{ADMIN}/{name}"
    with psycopg.connect(url, autocommit=True) as conn:
        conn.execute((ROOT / "db/tests/00_supabase_stub.sql").read_text())
        for f in sorted((ROOT / "db/migrations").glob("*.sql")):
            conn.execute(f.read_text())
        # existing product with a barcode typed in by the team
        conn.execute("select public.import_noon_catalog('excel', 'own.xlsx', null, '{}', %s::jsonb)",
                     (json.dumps([{"sku": "A1", "product_name": "Shampoo", "barcode": "6281000000011"}]),))
    yield url
    with psycopg.connect(ADMIN + "/postgres", autocommit=True) as admin:
        admin.execute(f'drop database "{name}" with (force)')


def one(url, sql):
    with psycopg.connect(url) as conn:
        return conn.execute(sql).fetchone()[0]


def test_daily_sync(dsn):
    client = FakeClient()
    with psycopg.connect(dsn) as conn:
        res = ns.sync(client, ns.NoonStore(conn), today=TODAY, sleep=lambda s: None)
    assert res["status"] == "completed"
    c = res["counts"]
    assert c["catalog"]["sku_column"] == "sku_child" and c["catalog"]["new"] == 2 and c["catalog"]["products"]["new"] == 1
    assert "Ratelimit" in c["fees"]["error"], "a failing report is written down, the others go on"
    assert ("noon_catalog_catalogexport", {"country": "sa", "noon_status": "live"}) in client.created
    assert "error" in c["catalog_not_live"] and c["catalog"]["not_live"] == 0, "no not-live report: the live one still goes in"
    # never the barcode from Noon; the team's barcode is kept; the new SKU is added without a barcode
    assert one(dsn, "select barcode from products where sku = 'A1'") == "6281000000011"
    assert one(dsn, "select barcode from products where sku = 'NEW1'") is None
    assert one(dsn, "select count(*) from products") == 2
    assert one(dsn, "select qty from noon_daily_stock where sku = 'A1' and day = '2026-11-30'") == 5
    assert one(dsn, "select count(*) from noon_daily_sales") == 2
    assert one(dsn, "select count(*) from noon_product_changes") == 0, "first day: nothing changed yet"
    # the FBN ledger: stored pieces by ASN and returns (0142)
    assert ("fbn_inventoryv2_ledgerdetailedview", {"country_code": "SA", "transaction_type": "inbound"}) in client.created
    assert c["ledger"]["inbound"]["rows"] == 2 and c["ledger"]["customer_return"]["rows"] == 1, c["ledger"]
    assert one(dsn, "select sum(qty) from noon_ledger where kind = 'inbound' and day = '2026-11-29'") == 8
    assert one(dsn, "select count(distinct reference_nr) from noon_ledger where kind = 'inbound'") == 2
    # every product checked on Noon (not only the live ones), with Noon's reasons
    assert c["listing"]["live"] == 1 and c["listing"]["not_live"] == 1, c["listing"]
    with psycopg.connect(dsn) as conn:
        r = conn.execute("select live, issues, content, net_stock from noon_listing_status where partner_sku = 'P-NEW'").fetchone()
    assert r[0] is False and r[1][0]["reason"] == "Brand restricted" and r[3] == 0, r
    assert "QC مرفوض: Wrong image" in r[2]["problems"] and "INVALID_BRAND: brand not approved" in r[2]["problems"], r[2]
    assert "خانة ناقصة: size" in r[2]["problems"] and r[2]["completeness"] == {"en": "80.0%"}
    assert ("content", "ZNEW") in client.calls
    assert one(dsn, "select content from noon_listing_status where partner_sku = 'P-A'") is None, "content check only when not live"
    # what pricing needs from Noon: the product type (read once) and the FBN shipment size
    with psycopg.connect(dsn) as conn:
        info = {r[0]: r[1:] for r in conn.execute(
            "select sku, product_type, size_class, volumetric_weight from noon_product_info").fetchall()}
    assert info["A1"][1:] == ("standard_parcel", Decimal("0.400")), info
    typed = [k for k, v in info.items() if v[0] == "hair_dryer"]
    assert typed and c["listing"]["types_read"] == len(typed), (info, c["listing"])
    assert c["pricing"]["products"] == 2 and c["stock"]["sizes"] == 1, c
    # Noon's final price (0070): asked from the Pricing API and it becomes «سعر Noon»
    assert c["live_prices"]["read"] >= 1 and any(x[0] == "pricing" and "P-A" in x[1] for x in client.calls), c
    assert one(dsn, "select price from noon_live_prices where partner_sku = 'P-A'") == 12
    # 0075: the storefront price (Offer API, read again for the new product after the base) is what the customer pays
    assert one(dsn, "select noon_base_price from products where sku = 'A1'") == Decimal("12.00")
    assert one(dsn, "select noon_price from products where sku = 'A1'") == Decimal("22.00")
    reads_day1 = client.calls.count(("content", "ZA"))

    # next day: sale price + end date changed, NEW1 gone from the live catalog, Buy Box lost, stock 5 → 4
    client.round = 1
    with psycopg.connect(dsn) as conn:
        res2 = ns.sync(client, ns.NoonStore(conn), today=TODAY + dt.timedelta(days=1), sleep=lambda s: None)
    # no not-live report read (the fake has none) → NEW1 stopped being live, not gone (0141)
    cat2 = res2["counts"]["catalog"]
    assert cat2["changed"] == 2 and cat2["unlisted"] == 0 and cat2["stopped_live"] == 1, cat2
    assert client.calls.count(("content", "ZA")) == reads_day1, "the product type is not read again"
    with psycopg.connect(dsn) as conn:
        lines = conn.execute("select sku, field, old_value, new_value from noon_product_changes order by id").fetchall()
    assert ("A1", "sale_price", "21.40", "22.00") in lines
    assert ("A1", "sale_end", "2032-01-01", "2032-01-02") in lines
    assert ("NEW1", "noon_status", "live", "not_live") in lines
    assert ("A1", "buy_box", "winning", "lost") in lines
    assert ("A1", "stock", "5", "4") in lines
    assert one(dsn, "select count(*) from products") == 2, "existing products are not added again"
    assert one(dsn, "select barcode from products where sku = 'A1'") == "6281000000011"


def test_refuses_unknown_sku_column(dsn, monkeypatch):
    """When the catalog's SKU column doesn't match our products, nothing is updated (no guessed matching)."""
    monkeypatch.setitem(REPORTS, "noon_catalog_catalogexport", [csv(
        "psku_code,partner_sku,sku_child,noon_title,price,active_price,is_active,noon_status",
        *[f"Z{i},P{i},ZZ{i},t,1,1,True,live" for i in range(50)])])
    with psycopg.connect(dsn, autocommit=True) as conn:
        rows = [{"sku": f"X{i}", "product_name": f"x{i}"} for i in range(120)]
        conn.execute("select public.import_noon_catalog('excel', 'many.xlsx', null, '{}', %s::jsonb)", (json.dumps(rows),))
    with psycopg.connect(dsn) as conn:
        res = ns.sync(FakeClient(), ns.NoonStore(conn), today=TODAY, sleep=lambda s: None)
    assert "مش متأكد" in res["counts"]["catalog"]["error"]
    assert one(dsn, "select count(*) from noon_offers") == 0


def test_repair_rows_with_unescaped_quote():
    header = ["partner_sku", "sku_child", "noon_title", "noon_brand", "price", "is_active"]
    rows = [["P1", "A1", 'Gauze Swabs, 4" x 4""', " 8 Ply", " 100 Pieces", "ChannelMED", "18.35", "True"],
            ["P2", "A2", "Fine", "arac", "5", "True"]]
    recs = ns.as_dicts(header, rows)
    assert recs[0]["sku_child"] == "A1" and recs[0]["noon_brand"] == "ChannelMED" and recs[0]["price"] == "18.35"
    assert recs[0]["noon_title"].startswith("Gauze Swabs") and "100 Pieces" in recs[0]["noon_title"]
    assert recs[1]["price"] == "5"
    bad: list[int] = []
    ns.as_dicts(["a", "b"], [["1", "2", "3"]], bad)
    assert bad == [1], "no name column → the row is left out, not read shifted"


def test_no_offer_api_access(dsn, monkeypatch):
    """Key without the Offer API: the listing step stops after 3 refusals and says why; the rest of the sync goes on."""
    def refuse(self, partner_sku, slash_as_is=False):
        raise NoonError("نون رد بخطأ 403 على /offer/v1/product/x: forbidden")
    monkeypatch.setattr(FakeClient, "product_offers", refuse)
    with psycopg.connect(dsn, autocommit=True) as conn:
        conn.execute("select public.import_noon_catalog('excel', 'p.xlsx', null, '{}', %s::jsonb)",
                     (json.dumps([{"sku": f"Q{i}", "partner_sku": f"PQ{i}"} for i in range(5)]),))
    with psycopg.connect(dsn) as conn:
        res = ns.sync(FakeClient(), ns.NoonStore(conn), today=TODAY, sleep=lambda s: None)
    assert "صلاحية على Offer API" in res["counts"]["listing"]["error"], res["counts"]["listing"]
    assert res["status"] == "completed" and "error" not in res["counts"]["sales"]


def test_allowlist_reads_only():
    from noon_catalog.noon_client import allowed
    assert allowed("GET", "/offer/v1/product/4015630064007%2F3") and allowed("POST", "/content/v1/product/content/get")
    assert allowed("GET", "/offer/v1/product/8700216564489/88"), "a Partner SKU with one / sent as is"
    assert not allowed("GET", "/offer/v1/product/a/b/c") and not allowed("GET", "/offer/v1/product/")
    assert not allowed("GET", "/offer/v1/product/../x") and not allowed("GET", "/offer/v1/product/a//b")
    assert allowed("POST", "/pricing/v1/pricing/get"), "Pricing API: read only"
    assert not allowed("POST", "/offer/v1/product/x") and not allowed("POST", "/pricing/v1/upsert")


def test_slash_partner_sku_and_unchanged_products(dsn, monkeypatch):
    """Partner SKU with "/": sent as is when the encoded form gets 404; if Noon still can't read it, Noon's Pricing
    API (active or not) + the FBN stock report give its status — never "Noon can't find it". Day 2: every product
    is asked again, even when nothing changed in the catalog or the stock (it can stop suddenly)."""
    with psycopg.connect(dsn, autocommit=True) as conn:
        conn.execute("select public.import_noon_catalog('excel', 'p.xlsx', null, '{}', %s::jsonb)",
                     (json.dumps([{"sku": "A1", "partner_sku": "P-A"}, {"sku": "S1", "partner_sku": "629/1"},
                                  {"sku": "S2", "partner_sku": "629/2"}, {"sku": "S3", "partner_sku": "629/3"}]),))
    monkeypatch.setattr(ns, "SAVE_EVERY", 1)
    client = FakeClient()
    with psycopg.connect(dsn) as conn:
        res = ns.sync(client, ns.NoonStore(conn), today=TODAY, sleep=lambda s: None)
    c = res["counts"]["listing"]
    assert "error" not in c, c
    assert c["slash_direct"] == 1 and c["slash_from_pricing"] == 2 and c["errors"] == 0, c
    with psycopg.connect(dsn) as conn:
        st = {r[0]: r[1:] for r in conn.execute("select partner_sku, live, error, content, issues from noon_listing_status")}
    assert st["629/1"][:2] == (True, None) and st["629/2"][:2] == (True, None), st
    assert st["629/2"][2]["source"] == "pricing_stock"
    assert st["629/3"][0] is False and st["629/3"][3] == [{"reason": "Inactive SKU"}], st["629/3"]
    assert ("offers", "629/1", True) in client.calls and ("pricing", ("629/2", "629/3")) in client.calls

    client2 = FakeClient()
    with psycopg.connect(dsn) as conn:
        res2 = ns.sync(client2, ns.NoonStore(conn), today=TODAY + dt.timedelta(days=1), sleep=lambda s: None)
    asked = {x[1] for x in client2.calls if x[0] == "offers"}
    assert {"P-A", "629/1", "629/2", "629/3"} <= asked, client2.calls
    assert res2["counts"]["listing"]["rows"] >= 4


def test_content_parent_and_attributes():
    """Content API: parent SKU = product SKU without "-1"; attributes come as {code: {"values": [...]}}."""
    assert ns.content_parent("Z7CBF76C85F1D51DBBDE1Z-1") == "Z7CBF76C85F1D51DBBDE1Z"
    assert ns.content_parent("N51556591A") == "N51556591A"
    got = ns.content_type({"attributes": {"brand": {"values": [{"value": "generic"}]},
                                          "family": {"values": [{"value": "health_nutrition"}]},
                                          "product_type": {"values": [{"value": "medical_supplies_equipment"}]},
                                          "product_subtype": {"values": [{"value": "clinical_equipment_aids"}]}}})
    assert got == {"brand": "generic", "family": "health_nutrition", "product_type": "medical_supplies_equipment",
                   "product_subtype": "clinical_equipment_aids"}, got
    assert ns.content_unavailable(NoonError("نون رد بخطأ 400 على /content: INVALID_ARGUMENT x"))


def test_problem_fixed_shows_in_history(dsn, monkeypatch):
    """A product with a problem is checked first every day; when Noon fixes it, the history says so."""
    monkeypatch.setitem(REPORTS, "noon_catalog_catalogexport", [csv(
        "psku_code,partner_sku,sku_child,noon_title,noon_brand,family_code,price,sale_price,sale_start_date,"
        "sale_end_date,active_price,is_active,noon_status,stock_fbn_net,partner_barcodes",
        "PC1,P-A,A1,Shampoo,arac,beauty,25,,,,25,True,live,5,", "PC2,P-NEW,NEW1,New,arac,home,10,,,,10,True,live,0,")])
    with psycopg.connect(dsn) as conn:
        ns.sync(FakeClient(), ns.NoonStore(conn), today=TODAY, sleep=lambda s: None)
    fixed = FakeClient()
    real = FakeClient.product_offers

    def now_live(self, partner_sku, slash_as_is=False):
        if partner_sku == "P-NEW":
            self.calls.append(("offers", partner_sku))
            return {"partner_sku": "P-NEW", "sku": "ZNEW", "offers": [
                {"country_code": "sa", "live_status": True, "is_active": True, "active_net_stock": 4,
                 "price": {"amount": 10}, "offer_issues": []}]}
        return real(self, partner_sku, slash_as_is)
    monkeypatch.setattr(FakeClient, "product_offers", now_live)
    with psycopg.connect(dsn) as conn:
        ns.sync(fixed, ns.NoonStore(conn), today=TODAY + dt.timedelta(days=1), sleep=lambda s: None)
    offers = [x[1] for x in fixed.calls if x[0] == "offers"]
    assert offers[0] == "P-NEW", "the product with a problem is checked first"
    with psycopg.connect(dsn) as conn:
        lines = conn.execute("select field, old_value, new_value from noon_product_changes"
                             " where sku = 'NEW1' and field in ('live', 'noon_issues')").fetchall()
    assert ("live", "false", "true") in lines and any(f == "noon_issues" and n is None for f, _, n in lines), lines


def test_listing_time_limit_goes_on_next_run(dsn, monkeypatch):
    """Out of time: the rest is left for the next run, which starts with the products never checked."""
    with psycopg.connect(dsn, autocommit=True) as conn:
        conn.execute("select public.import_noon_catalog('excel', 'p.xlsx', null, '{}', %s::jsonb)",
                     (json.dumps([{"sku": f"Q{i}", "partner_sku": f"PQ{i}"} for i in range(6)]),))
    ticks = iter(range(0, 100_000, 60))  # every look at the clock = 1 minute later
    with psycopg.connect(dsn) as conn:
        run = conn.execute("select public.start_noon_sync('manual')").fetchone()[0]
        r1 = ns.check_listings(FakeClient(), ns.NoonStore(conn), run, TODAY, sleep=lambda s: None,
                               clock=lambda: next(ticks), max_minutes=3)
        conn.execute("select public.finish_noon_sync(%s, 'completed'::public.run_status, '{}'::jsonb, '[]'::jsonb, null)",
                     (run,))
    assert r1["left_for_next_run"] > 0 and r1["rows"] > 0, r1
    with psycopg.connect(dsn) as conn:
        run = conn.execute("select public.start_noon_sync('manual')").fetchone()[0]
        r2 = ns.check_listings(FakeClient(), ns.NoonStore(conn), run, TODAY, sleep=lambda s: None)
    assert r2["left_for_next_run"] == 0 and one(dsn, "select count(*) from noon_listing_status") == 6


def test_only_some_steps(dsn):
    """The afternoon catch-up: only the sales report (and movement), nothing else touched."""
    with psycopg.connect(dsn) as conn:
        client = FakeClient()
        res = ns.sync(client, ns.NoonStore(conn), today=TODAY, sleep=lambda s: None, only={"sales", "movement"})
    assert res["status"] == "completed", res
    assert set(res["counts"]) == {"sales", "movement", "only"}, res["counts"]
    assert res["counts"]["sales"]["rows"] > 0


def test_content_image_picks_visible_lowest_sort():
    from noon_catalog.noon_sync import content_image
    c = {"images": [
        {"url": "https://f.nooncdn.com/p/3.jpg", "sort": 3, "visibility": "VISIBILITY_STATUS_VISIBLE"},
        {"url": "https://f.nooncdn.com/p/0.jpg", "sort": 0, "visibility": "VISIBILITY_STATUS_HIDDEN"},
        {"url": "https://f.nooncdn.com/p/1.jpg", "sort": 1, "visibility": "VISIBILITY_STATUS_VISIBLE",
         "review_status": "REVIEW_STATUS_INVALID"},
        {"url": "https://f.nooncdn.com/p/2.jpg", "sort": 2, "visibility": "VISIBILITY_STATUS_VISIBLE"},
    ]}
    assert content_image(c) == "https://f.nooncdn.com/p/2.jpg"
    assert content_image({}) is None and content_image(None) is None
    assert content_image({"images": [{"url": "http://x", "sort": 0}]}) is None


def test_content_print_changes_only_with_the_content():
    """0097: the fingerprint follows the title, attributes and pictures, not Noon's review status."""
    from noon_catalog.noon_sync import content_print
    base = {"attributes": {"product_title": {"values": [{"value": "Hair dryer 2000W"}]}, "brand": {"values": [{"value": "x"}]}},
            "images": [{"url": "https://f.nooncdn.com/p/1.jpg", "sort": 1}, {"url": "https://f.nooncdn.com/p/2.jpg", "sort": 2,
                                                                          "visibility": "VISIBILITY_STATUS_HIDDEN"}],
            "statuses": [{"qc": {"status": "QC_STATUS_PENDING"}}]}
    a = content_print(base)
    assert a["title"] == "Hair dryer 2000W" and a["image_count"] == 1 and a["attr_count"] == 2
    assert content_print({**base, "statuses": [{"qc": {"status": "QC_STATUS_APPROVED"}}]})["print"] == a["print"]
    edited = {**base, "attributes": {**base["attributes"], "product_title": {"values": [{"value": "Hair dryer 2200W"}]}}}
    assert content_print(edited)["print"] != a["print"]
    more = {**base, "images": base["images"] + [{"url": "https://f.nooncdn.com/p/3.jpg", "sort": 3}]}
    assert content_print(more)["print"] != a["print"] and content_print(more)["image_count"] == 2
    assert content_print({}) is None and content_print(None) is None


def test_listing_writes_content_prints(dsn):
    """Content read during the check is fingerprinted (0097); the same content read again stays one row."""
    with psycopg.connect(dsn, autocommit=True) as conn:
        conn.execute("select public.import_noon_catalog('excel', 'p.xlsx', null, '{}', %s::jsonb)",
                     (json.dumps([{"sku": "NEW1", "partner_sku": "P-NEW"}]),))
    for _ in range(2):
        with psycopg.connect(dsn) as conn:
            run = conn.execute("select public.start_noon_sync('manual')").fetchone()[0]
            r = ns.check_listings(FakeClient(), ns.NoonStore(conn), run, TODAY, sleep=lambda s: None, only_sku="NEW1")
            conn.execute("select public.finish_noon_sync(%s, 'completed'::public.run_status, '{}'::jsonb, '[]'::jsonb, null)", (run,))
            conn.commit()
        assert r["content_prints"] == 1, r
    assert one(dsn, "select count(*) from noon_content_prints where sku = 'NEW1'") == 1
    with psycopg.connect(dsn) as conn:
        assert ns.NoonStore(conn).print_wanted() == set()


def test_not_live_products_come_in(dsn, monkeypatch):
    """Products not live on Noon (stock ran out, switched off…) are read too; only the ones with activity (0140)."""
    monkeypatch.setitem(REPORTS, "noon_catalog_catalogexport:not_live", NOT_LIVE)
    client = FakeClient()
    with psycopg.connect(dsn) as conn:
        res = ns.sync(client, ns.NoonStore(conn), today=TODAY, sleep=lambda s: None,
                      only={"catalog_not_live", "catalog_start", "catalog"})
    c = res["counts"]
    assert c["catalog_not_live"] == {"rows": 3, "kept": 2, "new": 1}, c
    assert c["catalog"]["live"] == 2 and c["catalog"]["not_live"] == 1, c["catalog"]
    assert one(dsn, "select noon_status from noon_offers where sku = 'OUT1'") == "not_live"
    assert one(dsn, "select noon_status from noon_offers where sku = 'A1'") == "live", "a SKU in both reports is live"
    assert one(dsn, "select count(*) from noon_offers where sku = 'OLD1'") == 0, "no stock, no sales: left out"
    assert one(dsn, "select count(*) from products where sku = 'OUT1'") == 1
    # a live-only run (12:03 / 21:03) doesn't take the not-live product off the site
    with psycopg.connect(dsn) as conn:
        ns.sync(FakeClient(), ns.NoonStore(conn), today=TODAY, sleep=lambda s: None, only={"catalog_start", "catalog"})
    assert one(dsn, "select listed from noon_offers where sku = 'OUT1'") is True


def test_reconciliation_reads(dsn, monkeypatch):
    """«مطابقة نون» (0143): movements by day, sold pieces that left, the opening stock and every finance line."""
    cols = ("opening_quantity,inbound_quantity,vendor_return_quantity,disposal_quantity,customer_outbound_quantity,customer_return_quantity,"
            "transfer_in_quantity,transfer_out_quantity,transit_quantity,lost_quantity,found_quantity,damaged_quantity,other_quantity,closing_quantity")
    monkeypatch.setitem(REPORTS, "fbn_inventoryv2_ledgersummaryview", [csv(
        "date,location,nfsku,sku,partner_sku,partner_barcode,inventory_condition," + cols,
        "2026-12-31,SA,X,A1,P-A,bc1,SALEABLE,9,1,0,0,0,0,0,0,0,0,0,0,0,10",          # before the start: left out
        "2027-01-01,SA,X,A1,P-A,bc1,SALEABLE,10,0,0,0,-2,0,3,-4,1,0,0,0,0,8",
        "2027-01-01,SA,X,A1,P-A,bc1,UNSALEABLE,5,0,-1,0,0,0,0,0,0,0,0,0,0,2",        # 2 pieces liquidated: in no column
        "2027-01-02,SA,X,A1,P-A,bc1,SALEABLE,8,0,0,0,-1,0,0,0,0,0,0,0,0,7")])        # today: not over yet
    head = ("transaction_date,transaction_type,reference_nr,reference_type,country_code,warehouse_code,fulfillment_type,nfsku,sku,"
            "partner_sku,partner_barcode,inventory_condition,quantity_delta,qc_fail_item_identifier")
    monkeypatch.setitem(REPORTS, "fbn_inventoryv2_ledgerdetailedview:customer_outbound", [csv(
        head, *[f"{d},customer_outbound,{i},sale_item_nr,SA,W1,supermall,X,A1,P-A,bc1,SALEABLE,-1,"
                for d, i in (("2026-10-01", "OLD-1-P1"), ("2026-12-31", "N-1-P1"), ("2027-01-01", "N-2-P1"), ("2027-01-02", "N-3-P1"))])])
    monkeypatch.setitem(REPORTS, "fbn_inventory_fbninventorydetailreport", [csv(
        "close_date,barcode,pbarcode_canonical,sku,warehouse_code,title,inventory_type,qty", "d,bc1,bc1,A1,W1,T,saleable,9",
        "d,bc1,bc1,A1,W2,T,Damaged,1", "d,PH1,,,W1,,ASN Inbound QC Fail,1")])
    monkeypatch.setitem(REPORTS, "noon_financeweb_transactionviewreportonitemlevel", [csv(
        "Contract,Contract Title,Reference Nr,Order Nr,Item Nr,Order Date,Transaction Date,Title,SKUs,Partner SKUs,Transaction Type,Currency,Net Proceeds,"
        "Referral Fee including VAT,Fullfilment & Logistics Fees including VAT,Shipping Credits including VAT,Other Order Fees including VAT,"
        "Order Subsidies including VAT,Non-Order Fees including VAT,Non-Order Subsidies including VAT,Others including VAT,Total",
        "M,N,2026-12-31 Bank Transfer,NA,,,2026-12-31,Payment Disbursal,,,payment,SAR,0,0,0,0,0,0,0,0,-464.35,-464.35",
        "M,N,PS-1,NA,,,2026-12-30,Advertising Fee,,,statement_fee,SAR,0,0,0,0,0,0,-17.43,0,0,-17.43",
        "M,N,PS-1,N,N-1,2026-12-29,2026-12-30,T,A1,P-A,order,SAR,50,-5,-10,0,0,0,0,0,0,35",
        "M,N,PS-1,N,N-9,2026-12-29,2026-12-30,T,A1,P-A,order,SAR,50,-5,-10,0,0,0,0,0,0,35")])
    client = FakeClient()
    with psycopg.connect(dsn) as conn:
        c = ns.sync(client, ns.NoonStore(conn), today=dt.date(2027, 1, 2), sleep=lambda s: None, only={"fees", "recon"})["counts"]
        assert "error" not in c["recon"] and "error" not in c["fees"], c
        moves = conn.execute("select day::text, barcode, outbound, vendor_return, liquidation, transfer from noon_stock_moves").fetchall()
        assert moves == [("2027-01-01", "BC1", -2, -1, -2, -1)], moves
        assert {r[0] for r in conn.execute("select item_nr from noon_outbound_items")} == {"N-1", "N-2"}
        assert conn.execute("select day::text, barcode, qty from noon_recon_stock order by day").fetchall() == [
            ("2026-12-31", "BC1", 10), ("2027-01-01", "BC1", 10)]
        st = {r[0]: r[1] for r in conn.execute("select transaction_type, total from noon_statement_lines")}
        assert st == {"payment": Decimal("-464.35"), "statement_fee": Decimal("-17.43"), "order": Decimal("70.00")}, st
    # a stock day is read from the report labelled one day earlier
    labels = [p["close_date"] for code, p in client.created if code == "fbn_inventory_fbninventorydetailreport"]
    assert labels == ["2026-12-30", "2026-12-31"], labels
