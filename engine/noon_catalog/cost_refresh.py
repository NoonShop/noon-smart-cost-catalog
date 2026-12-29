"""Monthly cost refresh — Product Matching Engine + Purchase Order Analyzer.

For every SKU in the catalog:
  1. no barcode                         → no_barcode (review)
  2. barcode → Odoo product.product     → 0: barcode_not_in_odoo, >1: multiple_odoo_products (review)
     No product with exactly that barcode → searched like Odoo's own search: a barcode that CONTAINS ours (a zero
     before it, a digit after it…; owner, 2026-12-30). Exactly one product found → it's ours; several → nothing
     is chosen: review, with what was found (multiple_odoo_products).
  3. its confirmed purchase-order lines, whoever the buyer (owner decision 2026-12-28 — the buyer no longer counts):
     the unit cost is the AVERAGE PRICE WEIGHTED BY QUANTITY of the lines confirmed in the last 3 months
     (AVERAGE_DAYS). Lines of `outside_team_min_qty` (20) pieces or fewer are left out of the average — unless the
     3 months have only such small lines: then they are the price we have, and they are averaged.
     Nothing in the 3 months → the latest confirmed order, whenever it was (its lines averaged the same way).
     Only lines in the unit of measure of the latest line, and in SAR, are averaged.
     None at all → no_team_po (review, old cost kept).
  The latest line is kept as the cost's purchase order (with its vendor); how the cost was made is the reason.

Costs are never computed here: results are sent to public.apply_cost_result(), which owns every rule.
Field names come from the approved mapping (app_settings.odoo_field_mapping), never from the code.
Odoo is only read.

Usage:  python -m noon_catalog.cost_refresh [--trigger manual|scheduled]
"""
from __future__ import annotations

import argparse
import dataclasses
import datetime as dt
import os
import sys
from collections import defaultdict
from dataclasses import dataclass, field
from typing import Any

from .discovery import m2o, normalize_name
from .odoo_client import OdooClient, OdooError

CHUNK = 200
CURRENCY = "SAR"


class MappingError(RuntimeError):
    pass


# ---------------------------------------------------------------------------- mapping
@dataclass(frozen=True)
class Mapping:
    raw: dict[str, Any]

    def f(self, key: str) -> str:
        return self.raw["fields"][key]["name"]

    def has(self, key: str) -> bool:
        return key in self.raw["fields"]

    @classmethod
    def from_settings(cls, value: dict[str, Any]) -> "Mapping":
        if not value or not value.get("approved"):
            raise MappingError("ربط حقول Odoo غير معتمد بعد — لازم يتعمل الفحص ويتعتمد الأول")
        return cls(value)

    def validate(self, client: OdooClient) -> None:
        """Stop before touching anything if Odoo's structure changed since the mapping was approved."""
        problems = []
        cache: dict[str, dict] = {}
        for key, spec in self.raw["fields"].items():
            model = spec["model"]
            if model not in cache:
                cache[model] = client.fields_get(model)
            real = cache[model].get(spec["name"])
            if real is None:
                problems.append(f"{key}: الحقل {model}.{spec['name']} غير موجود")
            elif spec.get("type") and real.get("type") != spec["type"]:
                problems.append(f"{key}: نوع {model}.{spec['name']} أصبح {real.get('type')} بدل {spec['type']}")
        if problems:
            raise MappingError("بنية Odoo تغيّرت عن الربط المعتمد — أعد الفحص: " + "؛ ".join(problems))


# ---------------------------------------------------------------------------- team
@dataclass
class Team:
    ids: set[int]
    names: dict[int, str]
    links_found: list[tuple[int, int, str]] = field(default_factory=list)   # (buyer row id, odoo user id, name)
    all_users: dict[int, str] = field(default_factory=dict)                  # every Odoo user, for outside buyers
    warnings: list[str] = field(default_factory=list)


def resolve_team(client: OdooClient, buyers: list[dict]) -> Team:
    """Use stored Odoo user ids; for names not linked yet (e.g. new team members) look for an
    exact (normalised) name match among Odoo users and link it. Ambiguous names are never guessed."""
    users = client.search_read("res.users", [["active", "in", [True, False]]], ["name"], limit=20000)
    names = {u["id"]: u.get("name") or "" for u in users}
    by_norm: dict[str, list[int]] = defaultdict(list)
    for uid, name in names.items():
        by_norm[normalize_name(name)].append(uid)

    team = Team(ids=set(), names={}, all_users=names)
    for b in buyers:
        if not b["active"]:
            continue
        uid = b["odoo_user_id"]
        if uid is None:
            hits = by_norm.get(normalize_name(b["display_name_ar"]), [])
            if len(hits) == 1:
                uid = hits[0]
                team.links_found.append((b["id"], uid, names[uid]))
            elif len(hits) > 1:
                team.warnings.append(f"الاسم {b['display_name_ar']} مطابق لأكثر من مستخدم في Odoo — يحتاج ربط يدوي")
                continue
            else:
                continue   # no Odoo user yet: nothing to match, not an error
        team.ids.add(uid)
        team.names[uid] = names.get(uid) or b["display_name_ar"]
    return team


# ---------------------------------------------------------------------------- analyzer
@dataclass
class Outcome:
    status: str
    reason: str | None = None
    unit_price: float | None = None
    uom: str | None = None
    po_name: str | None = None
    po_id: int | None = None
    line_id: int | None = None
    buyer_name: str | None = None
    buyer_id: int | None = None
    order_date: str | None = None
    details: dict[str, Any] = field(default_factory=dict)
    vendor_name: str | None = None
    vendor_id: int | None = None
    qty: float | None = None


AVERAGE_DAYS = 90


def _fmt_qty(q) -> str:
    return f"{q:g}" if isinstance(q, (int, float)) else str(q)


def _num(v) -> float | None:
    """Odoo sends False for an empty number."""
    return None if v is None or isinstance(v, bool) else float(v)


def analyze_product(lines: list[dict], orders: dict[int, dict], team: Team, mp: Mapping,
                    min_qty: float = 20, today: dt.date | None = None) -> Outcome:
    """The cost of ONE Odoo product from its purchase-order lines (owner decision 2026-12-28):
    weighted average (by quantity) of the confirmed lines of the last AVERAGE_DAYS days, whoever bought;
    lines of `min_qty` pieces or fewer left out unless they are all there is; nothing recent → latest order."""
    lo, lp, lu = mp.f("line_order"), mp.f("line_price"), mp.f("line_uom")
    ob, od, on, oc = mp.f("order_buyers"), mp.f("order_date"), mp.f("order_name"), mp.f("order_currency")
    ov = mp.f("order_vendor") if mp.has("order_vendor") else None
    lq = mp.f("line_qty") if mp.has("line_qty") else None
    today = today or dt.date.today()

    usable, foreign = [], []
    for line in lines:
        order = orders.get(m2o(line.get(lo))[0])
        if not order or not order.get(od) or _num(line.get(lp)) is None:
            continue
        cur = m2o(order.get(oc))[1]
        (usable if cur in (None, CURRENCY) else foreign).append((line, order))
    if not usable:
        if foreign:
            return Outcome("ambiguous_po_lines", "طلبات الشراء بتاعة المنتج ده بعملة غير الريال السعودي — يحتاج مراجعة",
                           details={"currencies": sorted({m2o(o.get(oc))[1] or "" for _, o in foreign})})
        return Outcome("no_team_po", "مفيش أي طلب شراء مؤكد للمنتج ده في Odoo")

    since = (today - dt.timedelta(days=AVERAGE_DAYS)).isoformat()
    recent = [t for t in usable if str(t[1][od])[:10] >= since]
    qty_of = (lambda line: _num(line.get(lq))) if lq else (lambda line: None)
    if recent:
        # a line with no quantity can't be called small; it stays in
        big = [t for t in recent if qty_of(t[0]) is None or qty_of(t[0]) > min_qty]
        pool, small_only, method = (big or recent), not big, "recent"
    else:
        latest = max(str(o[od]) for _, o in usable)
        pool, small_only, method = [t for t in usable if str(t[1][od]) == latest], False, "latest"

    ref_line, ref_order = max(pool, key=lambda t: (str(t[1][od]), t[0]["id"]))
    uom = m2o(ref_line.get(lu))[1]
    same_uom = [t for t in pool if m2o(t[0].get(lu))[1] == uom]
    other_uom = len(pool) - len(same_uom)

    qtys = [qty_of(line) for line, _ in same_uom]
    total_qty = sum(q for q in qtys if q) if any(qtys) else None
    if all(q and q > 0 for q in qtys):
        price = sum(_num(line.get(lp)) * qty_of(line) for line, _ in same_uom) / total_qty
    else:   # some line without a quantity: a plain average
        price = sum(_num(line.get(lp)) for line, _ in same_uom) / len(same_uom)
    price = round(price, 4)

    order_names = []
    for _, o in sorted(same_uom, key=lambda t: (str(t[1][od]), t[0]["id"]), reverse=True):
        if o.get(on) not in order_names:
            order_names.append(o.get(on))
    buyer_ids = []
    for _, o in same_uom:
        for u in o.get(ob) or []:
            if u not in buyer_ids:
                buyer_ids.append(u)
    names = [team.all_users.get(u) or team.names.get(u) or str(u) for u in buyer_ids]
    vendor_id, vendor_name = m2o(ref_order.get(ov)) if ov else (None, None)

    shown = "، ".join(order_names[:4]) + (f" و{len(order_names) - 4} غيرهم" if len(order_names) > 4 else "")
    if method == "recent":
        if len(same_uom) == 1:
            reason = f"من طلب الشراء الوحيد في آخر 3 شهور ({shown})"
        else:
            reason = f"متوسط {len(same_uom)} سطر شراء في آخر 3 شهور، موزون بالكمية ({shown})"
        if small_only:
            reason += f" — كلها كميات {_fmt_qty(min_qty)} قطعة أو أقل، ومفيش غيرها"
    else:
        reason = f"مفيش شراء في آخر 3 شهور — من آخر طلب شراء ({shown}، {str(ref_order[od])[:10]})"
    if other_uom:
        reason += f" — اتساب {other_uom} سطر بوحدة غير «{uom}»"

    return Outcome(
        "matched",
        reason=reason,
        unit_price=price,
        uom=uom,
        po_name=ref_order.get(on),
        po_id=ref_order["id"],
        line_id=ref_line["id"],
        buyer_name="، ".join(names) if names else "بدون مشتري محدد",
        buyer_id=buyer_ids[0] if buyer_ids else None,
        order_date=ref_order[od],
        details={"method": "avg_3m" if method == "recent" else "latest_order", "lines": len(same_uom),
                 "orders": order_names, "since": since if method == "recent" else None,
                 "small_only": small_only, "other_uom_lines": other_uom,
                 "prices": [{"po": o.get(on), "price": _num(line.get(lp)), "qty": qty_of(line),
                             "date": str(o[od])[:10]} for line, o in same_uom][:30]},
        vendor_name=vendor_name or None,
        vendor_id=vendor_id or None,
        qty=total_qty,
    )


# ---------------------------------------------------------------------------- Odoo reads
def chunks(seq: list, n: int = CHUNK):
    for i in range(0, len(seq), n):
        yield seq[i:i + n]


def find_products_by_barcode(client: OdooClient, barcodes: list[str], mp: Mapping) -> dict[str, list[dict]]:
    bf = mp.f("product_barcode")
    found: dict[str, list[dict]] = defaultdict(list)
    for part in chunks(barcodes, 500):
        rows = client.search_read("product.product", [[bf, "in", part], ["active", "in", [True, False]]],
                                  [bf, "display_name"])
        for r in rows:
            found[r[bf]].append({"id": r["id"], "name": r.get("display_name")})
    return found


NEAR_LIMIT = 10


def find_near_by_barcode(client: OdooClient, barcode: str, mp: Mapping) -> list[dict]:
    """Odoo's own search for a barcode: every product whose barcode contains this one (archived ones too).
    Read-only. At most NEAR_LIMIT — more than one is already «not one», nothing is chosen then."""
    bf = mp.f("product_barcode")
    rows = client.search_read("product.product", [[bf, "ilike", barcode], ["active", "in", [True, False]]],
                              [bf, "display_name"], limit=NEAR_LIMIT)
    return [{"id": r["id"], "name": r.get("display_name"), "barcode": r.get(bf)} for r in rows]


def fetch_lines_and_orders(client: OdooClient, product_ids: list[int], team: Team, mp: Mapping,
                           min_qty: float = 20):
    """Every confirmed purchase-order line of these products, whoever the buyer (2026-12-28). Read-only."""
    lo, lpr = mp.f("line_order"), mp.f("line_product")
    lq = mp.f("line_qty") if mp.has("line_qty") else None
    base = [
        [f"{lo}.{mp.f('order_date')}", "!=", False],
        [mp.f("line_display_type"), "=", False],
    ]
    line_fields = [lo, lpr, mp.f("line_price"), mp.f("line_uom")] + ([lq] if lq else [])
    lines = client.search_read("purchase.order.line", [[lpr, "in", product_ids]] + base, line_fields, order="id")

    order_ids = sorted({m2o(line.get(lo))[0] for line in lines if m2o(line.get(lo))[0]})
    order_fields = [mp.f("order_name"), mp.f("order_date"), mp.f("order_buyers"), mp.f("order_currency")]
    if mp.has("order_vendor"):
        order_fields.append(mp.f("order_vendor"))
    orders: dict[int, dict] = {}
    for part in chunks(order_ids, 500):
        for o in client.search_read("purchase.order", [["id", "in", part]], order_fields):
            orders[o["id"]] = o
    by_product: dict[int, list[dict]] = defaultdict(list)
    for line in lines:
        by_product[m2o(line.get(lpr))[0]].append(line)
    return by_product, orders


# ---------------------------------------------------------------------------- run
def run(client: OdooClient, store, trigger: str, only_sku: str | None = None,
        request_id: int | None = None, today: dt.date | None = None) -> dict[str, Any]:
    """`store` is noon_catalog.db.Store (or a test double). `only_sku` limits the run to one product."""
    mp = Mapping.from_settings(store.load_setting("odoo_field_mapping"))
    run_id = store.start_cost_run(trigger, only_sku, request_id)
    try:
        mp.validate(client)
        team = resolve_team(client, store.load_buyers())
        for buyer_row_id, uid, name in team.links_found:
            store.link_buyer(buyer_row_id, uid, name)

        try:
            min_qty = float(store.load_setting("outside_team_min_qty") or 20)
        except (TypeError, ValueError):
            min_qty = 20.0
        products = store.load_products(only_sku)  # [{"sku":..., "barcode":...}]
        for p in products:
            if not p["barcode"]:
                store.apply(run_id, p["sku"], Outcome("no_barcode"))

        with_bc = [p for p in products if p["barcode"]]
        barcodes = sorted({p["barcode"] for p in with_bc})
        try:
            odoo_by_bc = find_products_by_barcode(client, barcodes, mp)
        except OdooError as exc:
            raise MappingError(f"تعذر البحث بالباركود في Odoo: {exc}") from None

        # Products that resolve to exactly one Odoo product
        resolved: dict[str, dict] = {}
        near_cache: dict[str, list[dict]] = {}
        for p in with_bc:
            hits = odoo_by_bc.get(p["barcode"], [])
            if not hits:
                # the way Odoo's search finds it: a barcode that contains ours
                if p["barcode"] not in near_cache:
                    try:
                        near_cache[p["barcode"]] = find_near_by_barcode(client, p["barcode"], mp)
                    except OdooError:
                        near_cache[p["barcode"]] = []
                near = near_cache[p["barcode"]]
                if len(near) == 1:
                    resolved[p["sku"]] = {**near[0], "near": True}
                elif near:
                    store.apply(run_id, p["sku"], Outcome(
                        "multiple_odoo_products",
                        f"مفيش صنف بالباركود ده بالظبط، والبحث في Odoo لقى {len(near)}{'+' if len(near) >= NEAR_LIMIT else ''} "
                        f"صنف باركودهم فيه الرقم ده — مش هيتعتمد واحد منهم، اختار الصح وصحّح الباركود",
                        details={"candidates": near, "near": True}))
                else:
                    store.apply(run_id, p["sku"], Outcome("barcode_not_in_odoo"))
            elif len(hits) > 1:
                store.apply(run_id, p["sku"], Outcome("multiple_odoo_products", details={"candidates": hits}))
            else:
                resolved[p["sku"]] = hits[0]

        odoo_ids = sorted({h["id"] for h in resolved.values()})
        results_by_odoo: dict[int, Outcome] = {}
        for part in chunks(odoo_ids):
            try:
                by_product, orders = fetch_lines_and_orders(client, part, team, mp, min_qty)
            except OdooError as exc:
                for pid in part:
                    results_by_odoo[pid] = Outcome("odoo_error", f"خطأ أثناء قراءة طلبات الشراء: {exc}")
                continue
            for pid in part:
                results_by_odoo[pid] = analyze_product(by_product.get(pid, []), orders, team, mp, min_qty, today)

        # Several SKUs may share one barcode: each SKU gets its own result row
        for sku, hit in resolved.items():
            out = results_by_odoo[hit["id"]]
            if hit.get("near") and out.status == "matched":
                # found by Odoo's search, the only result: say so with the cost
                out = dataclasses.replace(out, reason=(
                    f"الباركود مش متطابق بالظبط — Odoo فيه صنف واحد بس باركوده «{hit.get('barcode')}» فيه الرقم ده؛ "
                    f"اتعتمد. " + (out.reason or "")).strip())
            store.apply(run_id, sku, out, odoo_product={k: v for k, v in hit.items() if k != "near"})

        counts = store.finish_cost_run(run_id, "completed")
        counts["team_buyers"] = sorted(team.names.values())
        counts["warnings"] = team.warnings
        return counts
    except Exception as exc:
        store.finish_cost_run(run_id, "failed", str(exc)[:500])
        raise


def main() -> int:
    from . import config, db

    parser = argparse.ArgumentParser()
    parser.add_argument("--trigger", choices=["manual", "scheduled"], default="manual")
    args = parser.parse_args()
    try:
        client = OdooClient(config.odoo_config()).connect()
        with db.Store(config.database_url()) as store:
            # A run started from the website carries its request (whole catalog or one SKU).
            req = store.claim_sync_request() if args.trigger == "manual" else None
            only_sku = req["sku"] if req else None
            if only_sku:
                print(f"مزامنة منتج واحد: {only_sku}")
            counts = run(client, store, args.trigger, only_sku, req["id"] if req else None)
    except (OdooError, MappingError, config.ConfigError, db.DatabaseError) as exc:
        print(f"❌ {exc}", file=sys.stderr)
        return 1

    lines = [
        "# تحديث التكلفة",
        "",
        f"- المنتجات التي تم فحصها: **{counts.get('total', 0)}**",
        f"- تكلفة جديدة / طلب شراء أحدث: **{counts.get('cost_updated', 0)}**",
        f"- بدون تغيير: **{counts.get('cost_unchanged', 0)}**",
        f"- تحتاج مراجعة: **{counts.get('review', 0)}**",
        f"- حسب الحالة: `{counts.get('by_outcome', {})}`",
        "- الطريقة: متوسط سعر الشراء في آخر 3 شهور موزون بالكمية (أي مشتري)",
    ] + [f"- ⚠️ {w}" for w in counts["warnings"]]
    text = "\n".join(lines) + "\n"
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as fh:
            fh.write(text)
    print(text)
    return 0


if __name__ == "__main__":
    sys.exit(main())
