"""In-memory fake of an Odoo server speaking JSON-RPC and JSON-2, for tests only.
It records every method called so tests can prove the client never writes."""
from __future__ import annotations

from typing import Any


class FakeResponse:
    def __init__(self, status: int, body: Any):
        self.status_code = status
        self._body = body
        self.text = str(body)

    def json(self) -> Any:
        return self._body


def F(label, ftype, relation=None, store=True):
    return {"string": label, "type": ftype, "relation": relation, "store": store, "required": False}


SCHEMA = {
    "product.product": {
        "id": F("ID", "integer"), "display_name": F("Name", "char", store=False),
        "barcode": F("Barcode", "char"),
    },
    "product.template": {"id": F("ID", "integer"), "barcode": F("Barcode", "char", store=False)},
    "product.packaging": {"id": F("ID", "integer"), "barcode": F("Barcode", "char")},
    "purchase.order": {
        "id": F("ID", "integer"), "name": F("Order Reference", "char"),
        "user_id": F("Buyer", "many2one", "res.users"),
        "buyer_ids": F("Buyers", "many2many", "res.users"),
        "activity_user_id": F("Responsible User", "many2one", "res.users", store=False),
        "x_studio_user_id": F("Buyer", "many2one", "purchase.order"),
        "create_uid": F("Created by", "many2one", "res.users"),
        "date_order": F("Order Deadline", "datetime"),
        "currency_id": F("Currency", "many2one", "res.currency"),
        "state": F("Status", "selection"),
    },
    "purchase.order.line": {
        "id": F("ID", "integer"), "order_id": F("Order Reference", "many2one", "purchase.order"),
        "product_id": F("Product", "many2one", "product.product"),
        "product_uom": F("Unit of Measure", "many2one", "uom.uom"),
        "product_qty": F("Quantity", "float"), "price_unit": F("Unit Price", "float"),
        "display_type": F("Display Type", "selection"), "name": F("Description", "text"),
    },
    "uom.uom": {"id": F("ID", "integer"), "name": F("Unit", "char")},
    "res.users": {"id": F("ID", "integer"), "name": F("Name", "char"), "login": F("Login", "char"),
                  "active": F("Active", "boolean")},
}

SCHEMA.update({
    "stock.warehouse": {"id": F("ID", "integer"), "name": F("Warehouse", "char"), "code": F("Short Name", "char"),
                        "lot_stock_id": F("Location Stock", "many2one", "stock.location")},
    "stock.location": {"id": F("ID", "integer"), "name": F("Location Name", "char"),
                       "complete_name": F("Full Location Name", "char"), "usage": F("Location Type", "selection"),
                       "warehouse_id": F("Warehouse", "many2one", "stock.warehouse", store=False)},
    "stock.picking.type": {"id": F("ID", "integer"), "name": F("Operation Type", "char"), "code": F("Type", "selection"),
                           "warehouse_id": F("Warehouse", "many2one", "stock.warehouse"),
                           "default_location_src_id": F("Source", "many2one", "stock.location"),
                           "default_location_dest_id": F("Destination", "many2one", "stock.location")},
    "stock.picking": {"id": F("ID", "integer"), "name": F("Reference", "char"), "state": F("Status", "selection"),
                      "date_done": F("Date of Transfer", "datetime"), "origin": F("Source Document", "char"),
                      "picking_type_id": F("Operation Type", "many2one", "stock.picking.type"),
                      "location_id": F("Source Location", "many2one", "stock.location"),
                      "location_dest_id": F("Destination Location", "many2one", "stock.location")},
    "stock.move": {"id": F("ID", "integer"), "picking_id": F("Transfer", "many2one", "stock.picking"),
                   "product_id": F("Product", "many2one", "product.product"),
                   "product_uom_qty": F("Demand", "float"), "quantity": F("Quantity", "float"),
                   "product_uom": F("Unit", "many2one", "uom.uom"), "state": F("Status", "selection"),
                   "date": F("Date", "datetime"), "location_id": F("Source", "many2one", "stock.location"),
                   "location_dest_id": F("Destination", "many2one", "stock.location")},
})

USERS = {7: "Osama Gendy", 8: "حسين شوقى", 9: "Someone Else", 10: "عبدالله الوراقى", 11: "Old User"}
SAR, UNITS, CARTON = [1, "SAR"], [1, "Units"], [2, "Carton"]

DATA = {
    "purchase.order": [
        {"id": 1, "name": "P00001", "user_id": [7, USERS[7]], "buyer_ids": [10, 8], "x_studio_user_id": False, "create_uid": [2, "Admin"], "date_order": "2026-10-01 10:00:00", "currency_id": SAR, "state": "purchase"},
        {"id": 2, "name": "P00002", "user_id": [8, USERS[8]], "buyer_ids": [10], "x_studio_user_id": [1, "P00001"], "create_uid": [2, "Admin"], "date_order": "2026-10-05 10:00:00", "currency_id": SAR, "state": "purchase"},
        {"id": 3, "name": "P00003", "user_id": [9, USERS[9]], "buyer_ids": [], "x_studio_user_id": False, "create_uid": [2, "Admin"], "date_order": "2026-10-06 10:00:00", "currency_id": SAR, "state": "purchase"},
        {"id": 4, "name": "P00004", "user_id": False,         "buyer_ids": [], "x_studio_user_id": False, "create_uid": [2, "Admin"], "date_order": "2026-10-07 10:00:00", "currency_id": SAR, "state": "draft"},
    ],
    "purchase.order.line": [
        {"id": 11, "order_id": [1, "P00001"], "product_id": [100, "Shampoo"], "product_uom": UNITS,  "product_qty": 10, "price_unit": 10.0, "display_type": False, "name": "x"},
        {"id": 12, "order_id": [1, "P00001"], "product_id": [100, "Shampoo"], "product_uom": UNITS,  "product_qty": 5,  "price_unit": 9.5,  "display_type": False, "name": "x"},
        {"id": 13, "order_id": [2, "P00002"], "product_id": [101, "Soap"],    "product_uom": CARTON, "product_qty": 1,  "price_unit": 60.0, "display_type": False, "name": "x"},
        {"id": 14, "order_id": [2, "P00002"], "product_id": False,            "product_uom": False,  "product_qty": 0,  "price_unit": 0.0,  "display_type": "line_section", "name": "Section"},
    ],
    "product.product": [
        {"id": 100, "barcode": "6281"}, {"id": 101, "barcode": "6282"}, {"id": 102, "barcode": "6282"}, {"id": 103, "barcode": False},
    ],
    "product.packaging": [{"id": 1, "barcode": "9999"}],
    "stock.warehouse": [{"id": 1, "name": "صالة العرض", "code": "SR", "lot_stock_id": [20, "SR/Stock"]},
                        {"id": 2, "name": "نون شوب استور", "code": "NOON", "lot_stock_id": [30, "NOON/Stock"]}],
    "stock.location": [{"id": 20, "name": "Stock", "complete_name": "SR/صالة العرض", "usage": "internal", "warehouse_id": [1, "صالة العرض"]},
                       {"id": 30, "name": "Stock", "complete_name": "NOON/نون شوب استور", "usage": "internal", "warehouse_id": [2, "نون شوب استور"]},
                       {"id": 40, "name": "Vendors", "complete_name": "Partners/Vendors", "usage": "supplier"}],
    "stock.picking.type": [{"id": 5, "name": "تحويل لنون", "code": "internal", "warehouse_id": [1, "صالة العرض"],
                            "default_location_src_id": [20, "SR/صالة العرض"], "default_location_dest_id": [30, "NOON/نون شوب استور"]},
                           {"id": 6, "name": "Receipts", "code": "incoming", "warehouse_id": False,
                            "default_location_src_id": [40, "Partners/Vendors"], "default_location_dest_id": False}],
    "stock.picking": [
        {"id": 501, "name": "SR/INT/001", "state": "done", "date_done": "2026-09-01 10:00:00", "origin": False,
         "picking_type_id": [5, "تحويل لنون"], "location_id": [20, "SR/صالة العرض"], "location_dest_id": [30, "NOON/نون شوب استور"]},
        {"id": 502, "name": "SR/INT/002", "state": "done", "date_done": "2026-11-20 10:00:00", "origin": False,
         "picking_type_id": [5, "تحويل لنون"], "location_id": [20, "SR/صالة العرض"], "location_dest_id": [30, "NOON/نون شوب استور"]},
        {"id": 503, "name": "SR/INT/003", "state": "draft", "date_done": False, "origin": False,
         "picking_type_id": [5, "تحويل لنون"], "location_id": [20, "SR/صالة العرض"], "location_dest_id": [30, "NOON/نون شوب استور"]},
        {"id": 504, "name": "NOON/INT/001", "state": "done", "date_done": "2026-10-01 10:00:00", "origin": False,
         "picking_type_id": False, "location_id": [30, "NOON/نون شوب استور"], "location_dest_id": [20, "SR/صالة العرض"]},
    ],
    "stock.move": [
        {"id": 901, "picking_id": [502, "SR/INT/002"], "product_id": [100, "Shampoo"], "product_uom_qty": 12, "quantity": 12,
         "product_uom": UNITS, "state": "done", "date": "2026-11-20 10:00:00",
         "location_id": [20, "SR/صالة العرض"], "location_dest_id": [30, "NOON/نون شوب استور"]},
        {"id": 902, "picking_id": [502, "SR/INT/002"], "product_id": [103, "No barcode"], "product_uom_qty": 3, "quantity": 3,
         "product_uom": UNITS, "state": "done", "date": "2026-11-20 10:00:00",
         "location_id": [20, "SR/صالة العرض"], "location_dest_id": [30, "NOON/نون شوب استور"]},
    ],
    "product.template": [],
    "res.users": [{"id": k, "name": v, "login": f"u{k}", "active": k != 11} for k, v in USERS.items()],
}


def _match(rec: dict, domain: list) -> bool:
    for field, op, value in domain:
        v = rec.get(field, True if field == "active" else False)
        if field.endswith("_ids"):                     # many2many: list of ids
            if op == "!=" and value is False and not v:
                return False
            continue
        if isinstance(v, list):
            v = v[0]
        if op == "!=":
            if value is False and v in (False, None):
                return False
            if value is not False and v == value:
                return False
        if op in ("=", "child_of") and v != value:   # child_of: the fake has no sub-locations
            return False
        if op == "in" and v not in value:
            return False
        if op == ">=" and not (v not in (False, None) and str(v) >= str(value)):
            return False
    return True


class FakeOdoo:
    """Acts as a requests.Session."""

    def __init__(self, version=(17, 0), api_key="secret-key", db="prod"):
        self.version = version
        self.api_key, self.db = api_key, db
        self.calls: list[tuple[str, str]] = []

    # dispatch -----------------------------------------------------------
    def _exec(self, model: str, method: str, kw: dict) -> Any:
        self.calls.append((model, method))
        if model not in SCHEMA:
            raise KeyError(model)
        if method == "fields_get":
            return SCHEMA[model]
        domain = kw.get("domain", [])
        rows = [r for r in DATA.get(model, []) if _match(r, domain)]
        if not any(d[0] == "active" for d in domain):        # Odoo hides archived records by default
            rows = [r for r in rows if r.get("active", True)]
        if method == "search_count":
            return len(rows)
        if method == "search_read":
            if kw.get("order"):
                f, _, way = kw["order"].partition(" ")
                rows = sorted(rows, key=lambda r: (r.get(f) if isinstance(r.get(f), int) else str(r.get(f) or "")),
                              reverse=way.strip().lower() == "desc")
            if kw.get("offset"):
                rows = rows[kw["offset"]:]
            if kw.get("limit"):
                rows = rows[: kw["limit"]]
            fields = kw.get("fields") or list(SCHEMA[model])
            return [{"id": r["id"], **{f: r.get(f, False) for f in fields}} for r in rows]
        raise ValueError(f"fake does not implement {method}")

    def post(self, url: str, json=None, headers=None, timeout=None):  # noqa: A002
        path = url.split("://", 1)[-1].split("/", 1)[-1]
        path = "/" + path
        if path == "/web/webclient/version_info":
            return FakeResponse(200, {"result": {"server_version": f"{self.version[0]}.{self.version[1]}+e",
                                                 "server_version_info": [*self.version, 0, "final", 0, "e"]}})
        if path == "/jsonrpc":
            p = json["params"]
            if p["service"] == "common" and p["method"] == "authenticate":
                db, login, key, _ = p["args"]
                return FakeResponse(200, {"result": 5 if (key == self.api_key and db == self.db) else False})
            if p["service"] == "object":
                db, uid, key, model, method, args, kw = p["args"]
                if key != self.api_key:
                    return FakeResponse(200, {"error": {"message": "Access Denied"}})
                try:
                    return FakeResponse(200, {"result": self._exec(model, method, kw)})
                except KeyError:
                    return FakeResponse(200, {"error": {"data": {"message": f"Object {model} doesn't exist"}}})
        if path.startswith("/json/2/"):
            if self.version[0] < 19:
                return FakeResponse(404, {"message": "Not Found"})
            if (headers or {}).get("Authorization") != f"bearer {self.api_key}":
                return FakeResponse(401, {"message": "Invalid apikey"})
            _, _, _, model, method = path.split("/")
            try:
                return FakeResponse(200, self._exec(model, method, json or {}))
            except KeyError:
                return FakeResponse(404, {"message": f"model {model} not found"})
        return FakeResponse(404, {"message": "Not Found"})
