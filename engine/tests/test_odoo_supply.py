"""Showroom stock and open purchase orders read from (a fake) Odoo for the restock list (0039)."""
from __future__ import annotations

import datetime as dt

import pytest

from noon_catalog import odoo_supply as osu
from noon_catalog.odoo_client import OdooClient, OdooConfig
from tests.fake_odoo import DATA, SCHEMA, FakeOdoo

TODAY = dt.date(2026, 12, 8)


def client():
    return OdooClient(OdooConfig("https://odoo.example.com", "prod", "bot@shop", "secret-key"), session=FakeOdoo()).connect()


def test_read_supply(monkeypatch):
    monkeypatch.setattr(osu, "SHOWROOM", "SR/صالة العرض")
    monkeypatch.setitem(SCHEMA, "stock.quant", {"id": {}, "product_id": {}, "quantity": {}, "reserved_quantity": {},
                                                 "location_id": {}})
    monkeypatch.setitem(DATA, "stock.quant", [
        {"id": 1, "product_id": [100, "Shampoo"], "quantity": 30, "reserved_quantity": 2, "location_id": [20, "SR"]},
        {"id": 2, "product_id": [100, "Shampoo"], "quantity": 5, "reserved_quantity": 0, "location_id": [20, "SR"]},
        {"id": 3, "product_id": [100, "Shampoo"], "quantity": 99, "reserved_quantity": 0, "location_id": [30, "NOON"]},  # not showroom
    ])
    monkeypatch.setitem(DATA, "purchase.order.line", DATA["purchase.order.line"] + [
        {"id": 9001, "order_id": [700, "P0700"], "partner_id": [5, "Vendor"], "product_id": [100, "Shampoo"],
         "product_qty": 40, "qty_received": 10, "product_uom": [1, "Units"], "state": "purchase",
         "date_order": "2026-11-30 09:00:00", "date_planned": "2026-12-15 09:00:00"},
        {"id": 9002, "order_id": [701, "P0701"], "partner_id": [5, "Vendor"], "product_id": [100, "Shampoo"],
         "product_qty": 10, "qty_received": 10, "product_uom": [1, "Units"], "state": "purchase",      # fully received
         "date_order": "2026-11-30 09:00:00"},
        {"id": 9003, "order_id": [702, "P0702"], "partner_id": [5, "Vendor"], "product_id": [100, "Shampoo"],
         "product_qty": 10, "qty_received": 0, "product_uom": [1, "Units"], "state": "cancel",          # cancelled
         "date_order": "2026-11-30 09:00:00"},
        {"id": 9004, "order_id": [703, "P0703"], "partner_id": [5, "Vendor"], "product_id": [100, "Shampoo"],
         "product_qty": 10, "qty_received": 0, "product_uom": [1, "Units"], "state": "purchase",        # too old
         "date_order": "2024-01-01 09:00:00"},
    ])
    stock, lines, counts = osu.read_supply(client(), today=TODAY)
    bc = next(r["barcode"] for r in DATA["product.product"] if r["id"] == 100)
    assert stock == [{"barcode": bc, "qty": 35.0, "reserved": 2.0}], stock
    assert [ln["line_id"] for ln in lines] == [9001], lines
    assert lines[0]["po_name"] == "P0700" and lines[0]["barcode"] == bc and lines[0]["qty_received"] == 10
    assert counts["showroom_barcodes"] == 1 and counts["open_po_lines"] == 1
    assert "صالة العرض: 1 باركود" in osu.render_summary(counts)


def test_read_showroom_sales(monkeypatch):
    monkeypatch.setattr(osu, "SHOWROOM", "SR/صالة العرض")
    monkeypatch.setitem(DATA, "stock.location", DATA["stock.location"] + [
        {"id": 50, "name": "Customers", "complete_name": "Partners/Customers", "usage": "customer"}])
    monkeypatch.setitem(DATA, "stock.move", DATA["stock.move"] + [
        {"id": 951, "product_id": [100, "Shampoo"], "product_uom_qty": 4, "quantity": 4, "state": "done",
         "date": "2026-12-01 10:00:00", "location_id": [20, "SR"], "location_dest_id": [50, "Customers"]},     # sold
        {"id": 952, "product_id": [100, "Shampoo"], "product_uom_qty": 3, "quantity": False, "state": "done",
         "date": "2026-12-02 10:00:00", "location_id": [20, "SR"], "location_dest_id": [50, "Customers"]},     # sold (demand only)
        {"id": 953, "product_id": [100, "Shampoo"], "product_uom_qty": 1, "quantity": 1, "state": "done",
         "date": "2026-12-03 10:00:00", "location_id": [50, "Customers"], "location_dest_id": [20, "SR"]},     # brought back
        {"id": 954, "product_id": [100, "Shampoo"], "product_uom_qty": 9, "quantity": 9, "state": "done",
         "date": "2026-10-01 10:00:00", "location_id": [20, "SR"], "location_dest_id": [50, "Customers"]},     # too old
        {"id": 955, "product_id": [101, "Soap"], "product_uom_qty": 2, "quantity": 2, "state": "cancel",
         "date": "2026-12-03 10:00:00", "location_id": [20, "SR"], "location_dest_id": [50, "Customers"]},     # not done
    ])
    # the point of sale: the fake keeps the dotted fields as they are named in the domain
    monkeypatch.setitem(DATA, "pos.order.line", [
        {"id": 1, "product_id": [100, "Shampoo"], "qty": 2, "order_id.date_order": "2026-12-01 10:00:00",
         "order_id.state": "paid", "order_id.config_id.picking_type_id.default_location_src_id": 20},
        {"id": 2, "product_id": [100, "Shampoo"], "qty": -1, "order_id.date_order": "2026-12-02 10:00:00",
         "order_id.state": "paid", "order_id.config_id.picking_type_id.default_location_src_id": 20},       # refund
        {"id": 3, "product_id": [101, "Soap"], "qty": 5, "order_id.date_order": "2026-12-02 10:00:00",
         "order_id.state": "paid", "order_id.config_id.picking_type_id.default_location_src_id": 30},       # another shop
        {"id": 4, "product_id": [101, "Soap"], "qty": 5, "order_id.date_order": "2026-12-02 10:00:00",
         "order_id.state": "cancel", "order_id.config_id.picking_type_id.default_location_src_id": 20},     # cancelled
    ])
    monkeypatch.setitem(SCHEMA, "pos.order.line", {"id": {}, "product_id": {}, "qty": {}})
    rows, counts = osu.read_showroom_sales(client(), today=TODAY)
    assert rows == [{"barcode": "6281", "qty": 1.0}], rows
    assert counts["showroom_sales_source"] == "pos" and counts["showroom_delivered_pieces"] == 6, counts   # 4 + 3 − 1 delivered
    text = osu.render_summary({"showroom_barcodes": 1, "showroom_without_barcode": 0, "open_po_lines": 0,
                               "open_po_without_barcode": 0, **counts})
    assert "مبيعات صالة العرض (آخر 30 يوم، نقطة البيع): 1 باركود، 1 قطعة" in text and "كل التسليمات للعملاء من صالة العرض: 6" in text


def test_showroom_sales_without_pos(monkeypatch):
    """Point of sale only (owner, 2026-12-29): no point of sale read → no figures from the invoices, an error instead."""
    monkeypatch.setattr(osu, "SHOWROOM", "SR/صالة العرض")
    monkeypatch.setitem(DATA, "stock.location", DATA["stock.location"] + [
        {"id": 50, "name": "Customers", "complete_name": "Partners/Customers", "usage": "customer"}])
    monkeypatch.setitem(DATA, "stock.move", DATA["stock.move"] + [
        {"id": 961, "product_id": [100, "Shampoo"], "product_uom_qty": 4, "quantity": 4, "state": "done",
         "date": "2026-12-01 10:00:00", "location_id": [20, "SR"], "location_dest_id": [50, "Customers"]}])
    monkeypatch.delitem(SCHEMA, "pos.order.line", raising=False)
    monkeypatch.delitem(DATA, "pos.order.line", raising=False)
    import pytest
    with pytest.raises(osu.OdooError, match="نقطة البيع ماتقرتش"):
        osu.read_showroom_sales(client(), today=TODAY)
