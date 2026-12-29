"""Read-only: what the restock list needs from Odoo (owner request 2026-12-08).

  * showroom stock — on-hand quantity in «WH1/مستودع صالة العرض» (and anything under it), per barcode;
  * open purchase orders — order lines not fully received yet (draft / sent / to approve / confirmed),
    ordered in the last 365 days, per barcode;
  * the showroom's sales (owner, 2026-12-26) — the point-of-sale lines of the shops that sell from the showroom
    (refunds taken off) in the last 30 days, per barcode. The restock list keeps 60 days of them in the showroom.
    All deliveries to customers from the showroom (invoices and wholesale too) are counted beside it for the report;
    they are used only when Odoo has no point of sale.

Both are replaced as a whole on every run (public.apply_odoo_supply). Quantities are Odoo units (pieces);
the site converts them to Noon packs with the product's quantity. Nothing is written to Odoo.

Run: python -m noon_catalog.odoo_supply   (daily, after the Odoo cost refresh)
"""
from __future__ import annotations

import datetime as dt
import json
import os
import sys
from collections import defaultdict
from typing import Any

from .odoo_client import OdooClient, OdooError
from .odoo_noon_transfers import SHOWROOM, _m2o, location_id

PAGE = 2000
OPEN_STATES = ["draft", "sent", "to approve", "purchase"]
PO_DAYS = 365
SALES_DAYS = 30


def _page(client: OdooClient, model: str, domain: list, fields: list[str]) -> list[dict]:
    out: list[dict] = []
    offset = 0
    while True:
        rows = client.call(model, "search_read", domain=domain, fields=fields, limit=PAGE, offset=offset)
        out.extend(rows)
        if len(rows) < PAGE:
            return out
        offset += PAGE


def _barcodes(client: OdooClient, pids: list[int]) -> dict[int, tuple[str | None, str | None]]:
    out: dict[int, tuple[str | None, str | None]] = {}
    for i in range(0, len(pids), 500):
        for r in client.search_read("product.product", [["id", "in", pids[i:i + 500]], ["active", "in", [True, False]]],
                                    ["barcode", "display_name"], limit=1000):
            out[int(r["id"])] = ((r.get("barcode") or "").strip() or None, r.get("display_name") or None)
    return out


def read_supply(client: OdooClient, today: dt.date | None = None) -> tuple[list[dict], list[dict], dict[str, int]]:
    today = today or dt.date.today()
    showroom = location_id(client, SHOWROOM)
    quants = _page(client, "stock.quant", [["location_id", "child_of", showroom]],
                   ["product_id", "quantity", "reserved_quantity"])
    since = (today - dt.timedelta(days=PO_DAYS)).strftime("%Y-%m-%d 00:00:00")
    lines = [ln for ln in _page(client, "purchase.order.line",
                                [["state", "in", OPEN_STATES], ["date_order", ">=", since]],
                                ["order_id", "partner_id", "product_id", "product_qty", "qty_received", "product_uom",
                                 "date_planned", "date_order", "state"])
             if float(ln.get("product_qty") or 0) - float(ln.get("qty_received") or 0) > 0]

    pids = sorted({p for r in quants + lines if (p := _m2o(r.get("product_id"))[0])})
    names = _barcodes(client, pids)

    stock: dict[str, dict[str, float]] = defaultdict(lambda: {"qty": 0.0, "reserved": 0.0})
    no_bc_stock = 0
    for q in quants:
        bc = names.get(_m2o(q.get("product_id"))[0], (None, None))[0]
        if not bc:
            no_bc_stock += 1
            continue
        stock[bc]["qty"] += float(q.get("quantity") or 0)
        stock[bc]["reserved"] += float(q.get("reserved_quantity") or 0)
    stock_rows = [{"barcode": b, "qty": round(v["qty"], 3), "reserved": round(v["reserved"], 3)}
                  for b, v in stock.items() if v["qty"] > 0]

    line_rows = []
    for ln in lines:
        pid = _m2o(ln.get("product_id"))[0]
        bc, pname = names.get(pid, (None, None))
        line_rows.append({
            "line_id": ln["id"], "po_name": _m2o(ln.get("order_id"))[1], "state": ln.get("state"),
            "vendor": _m2o(ln.get("partner_id"))[1], "date_order": ln.get("date_order") or None,
            "date_planned": ln.get("date_planned") or None, "barcode": bc, "product_name": pname,
            "qty_ordered": float(ln.get("product_qty") or 0), "qty_received": float(ln.get("qty_received") or 0),
            "uom": _m2o(ln.get("product_uom"))[1],
        })
    counts = {"showroom_barcodes": len(stock_rows), "showroom_without_barcode": no_bc_stock,
              "open_po_lines": len(line_rows), "open_po_without_barcode": sum(1 for r in line_rows if not r["barcode"])}
    return stock_rows, line_rows, counts


def _qty(m: dict) -> float:
    q = m.get("quantity")
    return float(q if q not in (None, False) else (m.get("product_uom_qty") or 0))


POS_STATES = ["paid", "done", "invoiced"]


def _per_barcode(client: OdooClient, rows: list[dict], qty) -> dict[str, float]:
    pids = sorted({p for m in rows if (p := _m2o(m.get("product_id"))[0])})
    names = _barcodes(client, pids)
    per: dict[str, float] = defaultdict(float)
    for m in rows:
        bc = names.get(_m2o(m.get("product_id"))[0], (None, None))[0]
        if bc:
            per[bc] += qty(m)
    return per


def read_showroom_sales(client: OdooClient, today: dt.date | None = None) -> tuple[list[dict], dict[str, Any]]:
    """Pieces sold at the showroom's point of sale in the last SALES_DAYS days (refunds taken off), per barcode.
    Only the point of sale: invoiced orders (the platforms, wholesale) are never the showroom's speed (2026-12-29)."""
    today = today or dt.date.today()
    showroom = location_id(client, SHOWROOM)
    since = (today - dt.timedelta(days=SALES_DAYS)).strftime("%Y-%m-%d 00:00:00")
    counts: dict[str, Any] = {}

    # every delivery to a customer from the showroom (point of sale + invoices + wholesale): shown in the report only
    customers = [int(r["id"]) for r in client.search_read("stock.location", [["usage", "=", "customer"]], ["id"], limit=200)]
    moves_per: dict[str, float] = {}
    if customers:
        fields = ["product_id", "product_uom_qty", "quantity", "date"]
        sold = _page(client, "stock.move", [["location_id", "child_of", showroom], ["location_dest_id", "in", customers],
                                            ["state", "=", "done"], ["date", ">=", since]], fields)
        back = _page(client, "stock.move", [["location_id", "in", customers], ["location_dest_id", "child_of", showroom],
                                            ["state", "=", "done"], ["date", ">=", since]], fields)
        moves_per = _per_barcode(client, [{**m, "_s": 1} for m in sold] + [{**m, "_s": -1} for m in back],
                                 lambda m: m["_s"] * _qty(m))
        counts["showroom_delivered_pieces"] = round(sum(v for v in moves_per.values() if v > 0))

    # the point of sale: the shops whose stock comes from the showroom
    try:
        lines = _page(client, "pos.order.line",
                      [["order_id.date_order", ">=", since], ["order_id.state", "in", POS_STATES],
                       ["order_id.config_id.picking_type_id.default_location_src_id", "child_of", showroom]],
                      ["product_id", "qty"])
        per = _per_barcode(client, lines, lambda m: float(m.get("qty") or 0))
        counts.update(showroom_sales_source="pos", showroom_sales_lines=len(lines))
    except OdooError as exc:
        # the showroom's speed is its point of sale ONLY (owner, 2026-12-29 — never the invoices to the platforms):
        # no point of sale read → this run leaves the last figures as they are and says so
        raise OdooError(f"نقطة البيع ماتقرتش، ومبيعات صالة العرض فضلت زي آخر مرة: {str(exc).splitlines()[0][:200] if str(exc) else ''}") from exc
    rows = [{"barcode": b, "qty": round(q, 3)} for b, q in per.items() if q > 0]
    counts["showroom_sales_barcodes"] = len(rows)
    counts["showroom_sales_pieces"] = round(sum(r["qty"] for r in rows))
    return rows, counts


def sync_supply(client: OdooClient, store) -> dict[str, Any]:
    stock_rows, line_rows, counts = read_supply(client)
    store.call("select public.apply_odoo_supply(%s::jsonb, %s::jsonb)",
               json.dumps(stock_rows, ensure_ascii=False), json.dumps(line_rows, ensure_ascii=False, default=str))
    store.conn.commit()
    try:   # the showroom's sales never stop the stock / orders above
        sales_rows, sales_counts = read_showroom_sales(client)
        store.call("select public.apply_odoo_showroom_sales(%s::jsonb, %s)", json.dumps(sales_rows, ensure_ascii=False), SALES_DAYS)
        store.conn.commit()
        counts.update(sales_counts)
    except Exception as exc:  # noqa: BLE001 — reported in the summary, the run still succeeds
        store.conn.rollback()
        counts["showroom_sales_error"] = f"{type(exc).__name__}: {str(exc).splitlines()[0][:200] if str(exc) else ''}"
    return counts


def render_summary(c: dict[str, Any]) -> str:
    return ("# رصيد صالة العرض وطلبات الشراء المفتوحة (Odoo، قراءة بس)\n\n"
            f"- ✅ صالة العرض: {c['showroom_barcodes']} باركود عليه رصيد"
            f" (من غير باركود: {c['showroom_without_barcode']})\n"
            f"- ✅ طلبات شراء مفتوحة: {c['open_po_lines']} سطر (من غير باركود: {c['open_po_without_barcode']})\n"
            + (f"- ✅ مبيعات صالة العرض (آخر {SALES_DAYS} يوم، {'نقطة البيع' if c.get('showroom_sales_source') == 'pos' else 'كل التسليمات للعملاء'}):"
               f" {c['showroom_sales_barcodes']} باركود، {c.get('showroom_sales_pieces', 0)} قطعة"
               + (f" — كل التسليمات للعملاء من صالة العرض: {c['showroom_delivered_pieces']} قطعة" if 'showroom_delivered_pieces' in c else '')
               + "\n" if 'showroom_sales_barcodes' in c else '')
            + (f"- ⚠️ مبيعات صالة العرض ماتقرتش: {c['showroom_sales_error']}\n" if c.get('showroom_sales_error') else ''))


def main() -> int:
    from . import config
    from .db import DatabaseError, _connect
    from .noon_sync import NoonStore

    try:
        client = OdooClient(config.odoo_config()).connect()
        with _connect(config.database_url()) as conn:
            counts = sync_supply(client, NoonStore(conn))
    except (OdooError, config.ConfigError, DatabaseError) as exc:
        print(f"❌ {exc}", file=sys.stderr)
        return 1
    except Exception as exc:  # short message, no connection details
        print(f"❌ {type(exc).__name__}: {str(exc).splitlines()[0][:300] if str(exc) else ''}", file=sys.stderr)
        return 1
    text = render_summary(counts)
    print(text)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as fh:
            fh.write(text)
    return 0


if __name__ == "__main__":
    sys.exit(main())
