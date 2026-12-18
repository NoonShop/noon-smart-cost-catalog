"""Product pictures read from (a fake) Odoo for products Noon has no picture for (0080)."""
from __future__ import annotations

import base64
import json

from noon_catalog import odoo_images as oi
from noon_catalog.odoo_client import OdooClient, OdooConfig
from tests.fake_odoo import DATA, SCHEMA, FakeOdoo

PNG = base64.b64encode(b"\x89PNG\r\n\x1a\n" + b"x" * 40).decode()
SVG = base64.b64encode(b"<svg xmlns='http://www.w3.org/2000/svg'/>").decode()


class Rows:
    def __init__(self, rows): self.rows = rows
    def fetchall(self): return self.rows
    def fetchone(self): return self.rows[0] if self.rows else None


class FakeStore:
    def __init__(self, want):
        self.want, self.written = want, []
        self.conn = self
    def execute(self, sql, args=()):
        return Rows(self.want)
    def call(self, sql, *args):
        self.written += json.loads(args[0]); return len(self.written)
    def j(self, v): return json.dumps(v)


def client():
    return OdooClient(OdooConfig("https://odoo.example.com", "prod", "bot@shop", "secret-key"), session=FakeOdoo()).connect()


def test_pictures_from_odoo(monkeypatch):
    monkeypatch.setitem(SCHEMA, "product.product", {**SCHEMA["product.product"], "image_128": {"type": "binary"}})
    ids = [r["id"] for r in DATA["product.product"]][:3]
    pp = [dict(r) for r in DATA["product.product"]]
    for r in pp:
        r["image_128"] = {ids[0]: PNG, ids[1]: SVG}.get(r["id"], False)
    monkeypatch.setitem(DATA, "product.product", pp)
    store = FakeStore([("A-1", ids[0]), ("A-2", ids[0]), ("B", ids[1]), ("C", ids[2])])
    c = oi.sync_pictures(client(), store)
    assert c == {"wanted": 4, "saved": 2, "none": 2}, c
    by = {r["sku"]: r for r in store.written}
    assert by["A-1"]["mime"] == "image/png" and by["A-2"]["data"] == PNG
    assert "data" not in by["B"] and "data" not in by["C"]       # SVG placeholder / no picture: written down, not shown


def test_no_picture_field(monkeypatch):
    monkeypatch.setitem(SCHEMA, "product.product", {k: v for k, v in SCHEMA["product.product"].items()
                                                    if k not in ("image_128", "image_small")})
    assert oi.sync_pictures(client(), FakeStore([("A", 1)]))["saved"] == 0
