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
