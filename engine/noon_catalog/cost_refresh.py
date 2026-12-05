"""Monthly cost refresh — Product Matching Engine + Purchase Order Analyzer.

For every SKU in the catalog:
  1. no barcode                         → no_barcode (review)
  2. barcode → Odoo product.product     → 0: barcode_not_in_odoo, >1: multiple_odoo_products (review)
  3. PO lines of that product whose order has at least one Noon-team buyer and a confirmation date
                                        → none: fallback (owner decision 2026-11-29) to the latest confirmed
                                          PO of anyone whose line quantity is > outside_team_min_qty (20)
                                          → matched_outside_team (accepted, with a note); none either:
                                          no_team_po (review, old cost kept)
  4. latest confirmed order(s)          → one price/UoM: matched; several different prices: ambiguous_po_lines
  The vendor (purchase.order partner) and the line quantity are stored with the cost source.

Costs are never computed here: results are sent to public.apply_cost_result(), which owns every rule.
Field names come from the approved mapping (app_settings.odoo_field_mapping), never from the code.
Odoo is only read.

Usage:  python -m noon_catalog.cost_refresh [--trigger manual|scheduled]
"""
from __future__ import annotations

import argparse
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


def _pick_latest(usable, mp: Mapping):
    """usable = [(line, order, buyers)]. Returns (chosen tuple, None) or (None, ambiguity Outcome)."""
    lp, lu = mp.f("line_price"), mp.f("line_uom")
    od, on, oc = mp.f("order_date"), mp.f("order_name"), mp.f("order_currency")
    latest = max(o[od] for _, o, _ in usable)
    top = [t for t in usable if t[1][od] == latest]
    candidates = [{"po": o.get(on), "line_id": line["id"], "price": line.get(lp), "uom": m2o(line.get(lu))[1],
                   "currency": m2o(o.get(oc))[1]} for line, o, _ in top]
    if any(c["currency"] not in (None, CURRENCY) for c in candidates):
        return None, top, Outcome("ambiguous_po_lines", "أحدث طلب شراء بعملة غير الريال السعودي — يحتاج مراجعة",
                                  details={"candidates": candidates})
    if len({(c["price"], c["uom"]) for c in candidates}) > 1:
        return None, top, Outcome("ambiguous_po_lines",
                                  f"أحدث طلب شراء ({latest}) فيه أكثر من سطر/سعر لنفس المنتج — يحتاج مراجعة",
                                  details={"candidates": candidates})
    return min(top, key=lambda t: t[0]["id"]), top, None   # identical price/UoM: first line


def _fmt_qty(q) -> str:
    return f"{q:g}" if isinstance(q, (int, float)) else str(q)


def analyze_product(lines: list[dict], orders: dict[int, dict], team: Team, mp: Mapping,
                    min_qty: float = 20) -> Outcome:
    """Pick the cost for ONE Odoo product from its purchase-order lines.
    1) latest confirmed PO with a Noon-team buyer;
    2) none → latest confirmed PO of anyone whose line quantity is greater than `min_qty`
       (owner decision 2026-11-29) → matched_outside_team, with a note."""
    lo, lp, lu = mp.f("line_order"), mp.f("line_price"), mp.f("line_uom")
    ob, od, on = mp.f("order_buyers"), mp.f("order_date"), mp.f("order_name")
    ov = mp.f("order_vendor") if mp.has("order_vendor") else None
    lq = mp.f("line_qty") if mp.has("line_qty") else None

    team_usable, outside_usable = [], []
    for line in lines:
        order = orders.get(m2o(line.get(lo))[0])
        if not order or not order.get(od):
            continue
        buyers = order.get(ob) or []
        team_buyers = [u for u in buyers if u in team.ids]
        if team_buyers:
            team_usable.append((line, order, team_buyers))
        elif lq and (line.get(lq) or 0) > min_qty:
            outside_usable.append((line, order, buyers))

    outside = not team_usable
    usable = team_usable or outside_usable
    if not usable:
        return Outcome("no_team_po", "لا يوجد طلب شراء لهذا المنتج من مشتري فريق Noon، "
                       f"ولا طلب شراء من خارج الفريق بكمية أكبر من {_fmt_qty(min_qty)}" if lq else None)

    chosen, top, bad = _pick_latest(usable, mp)
    if bad:
        if outside:
            bad.reason = "مفيش طلب شراء من فريق Noon، وآخر طلب شراء من خارج الفريق: " + bad.reason
            bad.details["outside_team"] = True
        return bad

    line, order, buyers = chosen
    vendor_id, vendor_name = m2o(order.get(ov)) if ov else (None, None)
    qty = line.get(lq) if lq else None
    if isinstance(qty, bool):      # Odoo sends False for an empty number
        qty = None
    if outside:
        names = [team.all_users.get(u, str(u)) for u in buyers]
        buyer_name = "، ".join(names) if names else "بدون مشتري محدد"
    else:
        buyer_name = "، ".join(team.names.get(u, str(u)) for u in buyers)
    details = {"same_price_lines": len(top)} if len(top) > 1 else {}
    reason = None
    if outside:
        reason = (f"مفيش طلب شراء من فريق Noon — التكلفة من آخر طلب شراء ({order.get(on)}) "
                  f"للمشتري {buyer_name} بكمية {_fmt_qty(qty)} (أكبر من {_fmt_qty(min_qty)})")
        details["outside_team"] = True
    return Outcome(
        "matched_outside_team" if outside else "matched",
        reason=reason,
        unit_price=line.get(lp),
        uom=m2o(line.get(lu))[1],
        po_name=order.get(on),
        po_id=order["id"],
        line_id=line["id"],
        buyer_name=buyer_name,
        buyer_id=buyers[0] if buyers else None,
        order_date=order[od],
        details=details,
        vendor_name=vendor_name or None,
        vendor_id=vendor_id or None,
        qty=qty,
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


def fetch_lines_and_orders(client: OdooClient, product_ids: list[int], team: Team, mp: Mapping,
                           min_qty: float = 20):
    """Team lines for all products; for products with no team line, also the confirmed lines of
    anyone with quantity > min_qty (fallback). Read-only."""
    lo, lpr = mp.f("line_order"), mp.f("line_product")
    lq = mp.f("line_qty") if mp.has("line_qty") else None
    base = [
        [f"{lo}.{mp.f('order_date')}", "!=", False],
        [mp.f("line_display_type"), "=", False],
    ]
    line_fields = [lo, lpr, mp.f("line_price"), mp.f("line_uom")] + ([lq] if lq else [])
    lines = client.search_read("purchase.order.line",
                               [[lpr, "in", product_ids], [f"{lo}.{mp.f('order_buyers')}", "in", sorted(team.ids)]] + base,
                               line_fields, order="id")
    with_team = {m2o(line.get(lpr))[0] for line in lines}
    missing = [pid for pid in product_ids if pid not in with_team]
    if lq and missing:
        seen = {line["id"] for line in lines}
        for line in client.search_read("purchase.order.line",
                                       [[lpr, "in", missing], [lq, ">", min_qty]] + base, line_fields, order="id"):
            if line["id"] not in seen:
                lines.append(line)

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
        request_id: int | None = None) -> dict[str, Any]:
    """`store` is noon_catalog.db.Store (or a test double). `only_sku` limits the run to one product."""
    mp = Mapping.from_settings(store.load_setting("odoo_field_mapping"))
    run_id = store.start_cost_run(trigger, only_sku, request_id)
    try:
        mp.validate(client)
        team = resolve_team(client, store.load_buyers())
        for buyer_row_id, uid, name in team.links_found:
            store.link_buyer(buyer_row_id, uid, name)
        if not team.ids:
            raise MappingError("لا يوجد أي مشتري من فريق Noon مربوط بمستخدم في Odoo")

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
        for p in with_bc:
            hits = odoo_by_bc.get(p["barcode"], [])
            if not hits:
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
                results_by_odoo[pid] = analyze_product(by_product.get(pid, []), orders, team, mp, min_qty)

        # Several SKUs may share one barcode: each SKU gets its own result row
        for sku, hit in resolved.items():
            out = results_by_odoo[hit["id"]]
            store.apply(run_id, sku, out, odoo_product=hit)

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
        f"- مشترو الفريق المستخدمون: {'، '.join(counts['team_buyers'])}",
    ] + [f"- ⚠️ {w}" for w in counts["warnings"]]
    text = "\n".join(lines) + "\n"
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as fh:
            fh.write(text)
    print(text)
    return 0


if __name__ == "__main__":
    sys.exit(main())
