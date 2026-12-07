"""Transfers between the showroom and the Noon Shop Store stock, read from Odoo every day (read-only).

Owner (2026-12-01): the last inbound transfer to Noon's stock is in Odoo — transfers from "صالة العرض" to
"نون شوب استور" (inbound) and back (outbound). The Odoo discovery of 2026-12-01 found them as moves between the
locations below (2,107 done transfers to Noon since 2025-04-06, 412 back). Products are matched by barcode
(the barcode is how a product is known in Odoo). Nothing is written to Odoo; nothing is deleted in the site.

Owner (2026-12-07): stock that enters the Noon Shop Store by an inventory adjustment (Odoo "Inventory adjustment"
location → Noon Shop Store) counts as an inbound transfer too (source 'adjustment').

After reading, each product's growth / stagnation is computed again (public.refresh_movement).

Run: python -m noon_catalog.odoo_noon_transfers   (GitHub Actions, after the daily Noon sync)
"""
from __future__ import annotations

import datetime as dt
import os
import sys
from typing import Any

from .odoo_client import OdooClient, OdooError

SHOWROOM = "WH1/مستودع صالة العرض"
NOON_SHOP = "WH2/مستودع نون شوب استور"
PAGE = 2000
SAVE = 2000
OVERLAP_DAYS = 3          # every run reads again the last 3 days (moves validated late are not missed)
MOVE_FIELDS = ["picking_id", "product_id", "quantity", "product_uom_qty", "product_uom", "date", "state"]


class TransfersError(RuntimeError):
    pass


def _m2o(v: Any) -> tuple[int | None, str | None]:
    if isinstance(v, (list, tuple)) and v:
        return int(v[0]), (str(v[1]) if len(v) > 1 else None)
    return None, None


def location_id(client: OdooClient, name: str) -> int:
    rows = client.search_read("stock.location", [["complete_name", "=", name]], ["complete_name"], limit=2)
    if len(rows) != 1:
        raise TransfersError(f"المخزن «{name}» مش موجود في Odoo بالاسم ده بالظبط ({len(rows)}) — اتغيّر اسمه؟")
    return int(rows[0]["id"])


def read_moves(client: OdooClient, src: int | list[int], dst: int, since: dt.datetime | None) -> list[dict]:
    src_cond = ["location_id", "in", src] if isinstance(src, list) else ["location_id", "=", src]
    domain: list = [src_cond, ["location_dest_id", "=", dst], ["state", "=", "done"]]
    if since:
        domain.append(["date", ">=", since.astimezone(dt.timezone.utc).strftime("%Y-%m-%d %H:%M:%S")])
    out: list[dict] = []
    offset = 0
    while True:
        page = client.call("stock.move", "search_read", domain=domain, fields=MOVE_FIELDS, limit=PAGE,
                           offset=offset, order="id")
        out += page
        if len(page) < PAGE:
            return out
        offset += PAGE


def barcodes(client: OdooClient, product_ids: list[int]) -> dict[int, tuple[str | None, str | None]]:
    """product id → (barcode, name); archived products included (old transfers may use them)."""
    out: dict[int, tuple[str | None, str | None]] = {}
    for i in range(0, len(product_ids), 500):
        ids = product_ids[i:i + 500]
        for r in client.search_read("product.product", [["id", "in", ids], ["active", "in", [True, False]]],
                                    ["barcode", "display_name"], limit=len(ids)):
            out[int(r["id"])] = (r.get("barcode") or None, r.get("display_name"))
    return out


def sync_transfers(client: OdooClient, store) -> dict[str, Any]:
    """Reads the new done moves (both ways) and saves them; returns counts."""
    showroom, noon = location_id(client, SHOWROOM), location_id(client, NOON_SHOP)
    last = store.call("select max(done_at) from public.odoo_noon_transfers where source = 'showroom'")
    since = (last - dt.timedelta(days=OVERLAP_DAYS)) if last else None
    moves = [("in", "showroom", m) for m in read_moves(client, showroom, noon, since)] + \
            [("out", "showroom", m) for m in read_moves(client, noon, showroom, since)]
    # stock that appears in the Noon Shop Store by an inventory adjustment (first run: all of them)
    adj_locs = [int(r["id"]) for r in client.search_read("stock.location", [["usage", "=", "inventory"]], ["id"], limit=50)]
    adj_last = store.call("select max(done_at) from public.odoo_noon_transfers where source = 'adjustment'")
    adj_since = (adj_last - dt.timedelta(days=OVERLAP_DAYS)) if adj_last else None
    if adj_locs:
        moves += [("in", "adjustment", m) for m in read_moves(client, adj_locs, noon, adj_since)]
    pids = sorted({p for _, _, m in moves if (p := _m2o(m.get("product_id"))[0])})
    bc = barcodes(client, pids)
    rows = []
    for direction, source, m in moves:
        pid, pname = _m2o(m.get("product_id"))
        pick_id, pick_name = _m2o(m.get("picking_id"))
        qty = m.get("quantity")
        if qty in (None, False):
            qty = m.get("product_uom_qty")
        rows.append({"move_id": m["id"], "picking_id": pick_id, "picking_name": pick_name, "direction": direction,
                     "source": source,
                     "done_at": f"{m['date']}+00:00" if m.get("date") else None,   # Odoo dates are UTC
                     "odoo_product_id": pid, "barcode": (bc.get(pid) or (None, None))[0],
                     "product_name": (bc.get(pid) or (None, pname))[1] or pname, "qty": qty,
                     "uom": _m2o(m.get("product_uom"))[1]})
    saved = 0
    for i in range(0, len(rows), SAVE):
        saved += store.call("select public.apply_odoo_noon_transfers(%s::jsonb)", store.j(rows[i:i + SAVE])) or 0
    store.conn.commit()
    return {"since": since.isoformat() if since else "all",
            "in": sum(d == "in" and s == "showroom" for d, s, _ in moves),
            "out": sum(d == "out" for d, _, _ in moves),
            "adjustments": sum(s == "adjustment" for _, s, _ in moves), "saved": saved,
            "without_barcode": sum(1 for r in rows if not r["barcode"])}


def render_summary(res: dict[str, Any]) -> str:
    t = res.get("transfers", {})
    out = ["# تحويلات صالة العرض ↔ نون شوب استور (Odoo) + النمو والركود", ""]
    if "error" in t:
        out.append(f"- ❌ التحويلات: {t['error']}")
    else:
        out.append(f"- ✅ التحويلات من {t.get('since')}: {t.get('in', 0)} سطر وارد لنون، {t.get('out', 0)} راجع، "
                   f"{t.get('adjustments', 0)} تسوية جرد دخّلت بضاعة (من غير باركود: {t.get('without_barcode', 0)})")
    out.append(f"- ✅ النمو والركود اتحسبوا لـ {res.get('movement', 0)} منتج")
    return "\n".join(out) + "\n"


def main() -> int:
    from . import config
    from .db import DatabaseError, _connect
    from .noon_sync import NoonStore

    try:
        dsn = config.database_url()
        client = OdooClient(config.odoo_config()).connect()
        with _connect(dsn) as conn:
            store = NoonStore(conn)
            res: dict[str, Any] = {}
            try:
                res["transfers"] = sync_transfers(client, store)
            except (OdooError, TransfersError) as exc:
                conn.rollback()
                res["transfers"] = {"error": str(exc)[:300]}
            res["movement"] = store.call("select public.refresh_movement()")
            conn.commit()
    except (OdooError, config.ConfigError, DatabaseError) as exc:
        print(f"❌ {exc}", file=sys.stderr)
        return 1
    except Exception as exc:  # short message, no connection details
        print(f"❌ {type(exc).__name__}: {str(exc).splitlines()[0][:300] if str(exc) else ''}", file=sys.stderr)
        return 1
    summary = render_summary(res)
    step_summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if step_summary:
        with open(step_summary, "a", encoding="utf-8") as fh:
            fh.write(summary)
    print(summary)
    return 0 if "error" not in res["transfers"] else 1


if __name__ == "__main__":
    sys.exit(main())
