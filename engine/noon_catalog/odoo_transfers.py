"""Odoo discovery — transfers between the showroom and the Noon Shop Store stock (read-only).

Owner (2026-12-01): the date of the last inbound transfer to Noon's stock is in Odoo, in the transfers
"from the showroom (صالة العرض) to Noon Shop Store (نون شوب استور)", and the other way round (back from Noon).
Before anything reads them every day, this finds — from the real Odoo — which models, fields, warehouses,
locations and operation types hold them. Nothing is assumed: field names come from fields_get, and only fields
that exist are asked for. Reads only (search_read / search_count / fields_get).
"""
from __future__ import annotations

from collections import Counter
from typing import Any

from .odoo_client import OdooClient, OdooError

MODELS = ["stock.warehouse", "stock.location", "stock.picking.type", "stock.picking", "stock.move", "stock.move.line"]
# words that point to the two places (after normalize_name: no spaces, ة→ه, أ→ا)
HINTS = ("نون", "noon", "شوب", "shop", "صاله", "عرض", "showroom", "معرض")
SAMPLE = 5


def _norm(s: Any) -> str:
    from .discovery import normalize_name
    return normalize_name(str(s or ""))


def _have(fields: dict[str, dict], names: list[str]) -> list[str]:
    return [n for n in names if n in fields]


def _name(v: Any) -> str | None:
    if isinstance(v, (list, tuple)) and len(v) > 1:
        return str(v[1])
    return None if v in (False, None) else str(v)


def _id(v: Any) -> int | None:
    if isinstance(v, (list, tuple)) and v:
        return int(v[0])
    return int(v) if isinstance(v, int) and not isinstance(v, bool) else None


def discover_transfers(client: OdooClient) -> dict[str, Any]:
    out: dict[str, Any] = {"models": {}, "warehouses": [], "locations": [], "picking_types": [], "pairs": [],
                           "samples": [], "warnings": []}
    warn = out["warnings"].append
    fields: dict[str, dict[str, dict]] = {}
    for m in MODELS:
        try:
            fields[m] = client.fields_get(m)
            out["models"][m] = {"available": True, "fields": sorted(fields[m])}
        except OdooError as exc:
            out["models"][m] = {"available": False, "error": str(exc)[:200]}
            warn(f"{m} مش متاح للمستخدم ده أو مش موجود: {str(exc)[:120]}")
    if "stock.location" not in fields or "stock.picking" not in fields:
        warn("مفيش صلاحية قراءة على المخازن/التحويلات — محتاج صلاحية قراءة على Inventory للمستخدم ده")
        return out

    # 1) warehouses + locations whose name points to the showroom or Noon
    if "stock.warehouse" in fields:
        wf = _have(fields["stock.warehouse"], ["name", "code", "lot_stock_id", "view_location_id", "company_id"])
        out["warehouses"] = [{k: (_name(r.get(k)) if k.endswith("_id") else r.get(k)) for k in ["id", *wf]}
                             for r in client.search_read("stock.warehouse", [], wf, limit=100)]
    lf = _have(fields["stock.location"], ["complete_name", "name", "usage", "location_id", "warehouse_id"])
    locs = client.search_read("stock.location", [], lf, limit=2000)
    cand = [r for r in locs if any(h in _norm(r.get("complete_name") or r.get("name")) for h in HINTS)]
    out["locations"] = [{"id": r["id"], "name": r.get("complete_name") or r.get("name"), "usage": r.get("usage"),
                         "warehouse": _name(r.get("warehouse_id"))} for r in cand]
    out["locations_total"] = len(locs)
    if not cand:
        warn("مالقيتش مخزن اسمه فيه صالة/عرض/نون/شوب — محتاج اسم المخزن زي ما هو في Odoo")

    # 2) operation types (transfers) that go from / to those places
    if "stock.picking.type" in fields:
        tf = _have(fields["stock.picking.type"], ["name", "code", "warehouse_id", "default_location_src_id",
                                                  "default_location_dest_id", "sequence_code"])
        ids = {c["id"] for c in out["locations"]}
        for r in client.search_read("stock.picking.type", [], tf, limit=500):
            src, dst = _id(r.get("default_location_src_id")), _id(r.get("default_location_dest_id"))
            if src in ids or dst in ids or any(h in _norm(r.get("name")) for h in HINTS) \
                    or any(h in _norm(_name(r.get("warehouse_id"))) for h in HINTS):
                out["picking_types"].append({"id": r["id"], "name": r.get("name"), "code": r.get("code"),
                                             "warehouse": _name(r.get("warehouse_id")),
                                             "from": _name(r.get("default_location_src_id")),
                                             "to": _name(r.get("default_location_dest_id"))})

    # 3) how many done transfers go between each pair of those places, and when (first / last)
    pf = fields["stock.picking"]
    date_f = next((f for f in ("date_done", "date") if f in pf), None)
    for a in out["locations"]:
        for b in out["locations"]:
            if a["id"] == b["id"]:
                continue
            dom = [["location_id", "=", a["id"]], ["location_dest_id", "=", b["id"]]]
            n_all = client.call("stock.picking", "search_count", domain=dom)
            if not n_all:
                continue
            n_done = client.call("stock.picking", "search_count", domain=dom + [["state", "=", "done"]])
            pair = {"from": a["name"], "to": b["name"], "from_id": a["id"], "to_id": b["id"],
                    "transfers": n_all, "done": n_done}
            if date_f and n_done:
                first = client.search_read("stock.picking", dom + [["state", "=", "done"]], [date_f], limit=1,
                                           order=f"{date_f} asc")
                last = client.search_read("stock.picking", dom + [["state", "=", "done"]], [date_f], limit=1,
                                          order=f"{date_f} desc")
                pair["first"] = first[0].get(date_f) if first else None
                pair["last"] = last[0].get(date_f) if last else None
            out["pairs"].append(pair)
    out["pairs"].sort(key=lambda p: -p["done"])
    out["picking_date_field"] = date_f
    if out["locations"] and not out["pairs"]:
        warn("مالقيتش تحويلات بين المخازن دي — ممكن التحويلات بتعدّي على مخزن وسيط (Transit)")

    # 4) a few real transfers of the busiest pairs: their lines (product, quantity, unit, dates)
    mf = fields.get("stock.move", {})
    move_fields = _have(mf, ["product_id", "product_uom_qty", "quantity", "quantity_done", "product_qty",
                             "product_uom", "state", "date", "location_id", "location_dest_id", "picking_id"])
    out["move_qty_fields"] = sorted(n for n, f in mf.items() if f.get("type") == "float"
                                    and any(h in n for h in ("qty", "quantity")))
    pick_fields = _have(pf, ["name", "state", "date_done", "scheduled_date", "date", "origin", "picking_type_id",
                             "location_id", "location_dest_id"])
    barcodes: Counter = Counter()
    for pair in out["pairs"][:4]:
        dom = [["location_id", "=", pair["from_id"]], ["location_dest_id", "=", pair["to_id"]], ["state", "=", "done"]]
        for p in client.search_read("stock.picking", dom, pick_fields, limit=SAMPLE,
                                    order=f"{date_f} desc" if date_f else "id desc"):
            row = {k: (_name(p.get(k)) if k.endswith("_id") else p.get(k)) for k in pick_fields}
            row["pair"] = f"{pair['from']} → {pair['to']}"
            if "picking_id" in mf and move_fields:
                moves = client.search_read("stock.move", [["picking_id", "=", p["id"]]], move_fields, limit=50)
                row["lines"] = len(moves)
                row["moves"] = [{k: (_name(m.get(k)) if k.endswith("_id") or k == "product_uom" else m.get(k))
                                 for k in move_fields if k != "picking_id"} for m in moves[:5]]
                pids = sorted({_id(m.get("product_id")) for m in moves if _id(m.get("product_id"))})
                if pids:
                    for pr in client.search_read("product.product", [["id", "in", pids]], ["barcode"], limit=len(pids)):
                        barcodes["with_barcode" if pr.get("barcode") else "without_barcode"] += 1
            out["samples"].append(row)
    out["sample_products_barcode"] = dict(barcodes)
    return out


def render_transfers(t: dict[str, Any]) -> list[str]:
    """Structural summary: places, operation types, counts, dates and field names (no prices)."""
    out = ["", "## التحويلات بين صالة العرض ونون (للركود)"]
    for m, info in t.get("models", {}).items():
        out.append(f"- `{m}`: " + (f"{len(info['fields'])} حقل" if info["available"] else f"غير متاح ({info['error']})"))
    if t.get("locations"):
        out.append(f"- المخازن المرشحة ({len(t['locations'])} من {t.get('locations_total')}): "
                   + "، ".join(f"{l['name']} (#{l['id']}, {l['usage']})" for l in t["locations"]))
    if t.get("picking_types"):
        out.append("- أنواع التحويل: " + "، ".join(
            f"{p['name']} [{p['code']}] {p['from'] or '?'} → {p['to'] or '?'}" for p in t["picking_types"]))
    for p in t.get("pairs", []):
        out.append(f"- {p['from']} → {p['to']}: {p['done']} تحويل منتهي من {p['transfers']} "
                   f"(أول {p.get('first') or '—'}، آخر {p.get('last') or '—'})")
    if t.get("move_qty_fields"):
        out.append(f"- حقول الكمية في stock.move: `{', '.join(t['move_qty_fields'])}`")
    if t.get("sample_products_barcode"):
        out.append(f"- منتجات العينة: {t['sample_products_barcode']}")
    out += [f"- ⚠️ {w}" for w in t.get("warnings", [])]
    return out
