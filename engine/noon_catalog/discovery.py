"""Odoo discovery — run once before the cost engine is enabled (and again after Odoo upgrades).

Reads ONLY. It finds, from the real Odoo database:
  * Odoo version and API protocol
  * the actual fields of products, packagings, purchase orders and their lines
  * candidate Buyer / Purchaser fields (many2one → res.users on purchase.order)
  * where barcodes live
  * how products appear inside purchase-order lines (duplicates, section lines, UoMs, currencies, states)
  * which Odoo users act as buyers, with suggested matches to the Noon team list

Nothing is decided automatically: the report is reviewed, then the field mapping is approved.

Usage (env vars from GitHub Secrets):  python -m noon_catalog.discovery
"""
from __future__ import annotations

import datetime as dt
import difflib
import json
import os
import re
import sys
from collections import Counter, defaultdict
from typing import Any

from .odoo_client import OdooClient, OdooError

MODELS = [
    "product.product",
    "product.template",
    "product.packaging",
    "purchase.order",
    "purchase.order.line",
    "uom.uom",
    "res.users",
]

SAMPLE_ORDERS = 40
BUYER_SCAN_LIMIT = 5000
BARCODE_SCAN_LIMIT = 50000


# ---------------------------------------------------------------------------- helpers
def m2o(value: Any) -> tuple[int | None, str | None]:
    """Normalise a many2one value from either API flavour."""
    if value in (False, None):
        return None, None
    if isinstance(value, (list, tuple)) and value:
        return int(value[0]), (str(value[1]) if len(value) > 1 else None)
    if isinstance(value, dict):
        return value.get("id"), value.get("display_name") or value.get("name")
    if isinstance(value, int):
        return value, None
    return None, str(value)


_AR_DIACRITICS = re.compile(r"[ً-ْـ]")


def normalize_name(name: str) -> str:
    s = _AR_DIACRITICS.sub("", name or "").strip().lower()
    s = re.sub("[أإآ]", "ا", s)
    s = s.replace("ة", "ه").replace("ى", "ي")
    s = re.sub(r"\s+", "", s)
    return s


def compact_fields(fields: dict[str, dict]) -> list[dict]:
    return [
        {"name": n, "label": f.get("string"), "type": f.get("type"), "relation": f.get("relation"),
         "store": f.get("store"), "required": f.get("required")}
        for n, f in sorted(fields.items())
    ]


def pick(fields: dict[str, dict], *, types: set[str] | None = None, relation: str | None = None,
         name_has: tuple[str, ...] = (), label_has: tuple[str, ...] = ()) -> list[str]:
    """Return field names that match the given type/relation and name-or-label hints."""
    out = []
    for name, f in fields.items():
        if types and f.get("type") not in types:
            continue
        if relation and f.get("relation") != relation:
            continue
        if name_has or label_has:
            label = (f.get("string") or "").lower()
            if not (any(h in name.lower() for h in name_has) or any(h in label for h in label_has)):
                continue
        out.append(name)
    return sorted(out)


# ---------------------------------------------------------------------------- discovery
def discover(client: OdooClient, team_names: list[str]) -> dict[str, Any]:
    report: dict[str, Any] = {
        "generated_at": dt.datetime.now(dt.timezone.utc).isoformat(),
        "odoo": {
            "server_version": (client.version_info or {}).get("server_version"),
            "server_version_info": (client.version_info or {}).get("server_version_info"),
            "protocol": client.protocol,
        },
        "models": {},
        "candidates": {},
        "sample": {},
        "analysis": {},
        "team_matching": {},
        "warnings": [],
    }
    warn = report["warnings"].append

    # 1) Real fields of each model
    fields: dict[str, dict[str, dict]] = {}
    for model in MODELS:
        try:
            fields[model] = client.fields_get(model)
            report["models"][model] = {"available": True, "fields": compact_fields(fields[model])}
        except OdooError as exc:
            report["models"][model] = {"available": False, "error": str(exc)}
            warn(f"الموديل {model} غير متاح لهذا المستخدم أو غير موجود: {exc}")

    po = fields.get("purchase.order", {})
    pol = fields.get("purchase.order.line", {})
    if not po or not pol:
        warn("لا يمكن متابعة الفحص بدون purchase.order و purchase.order.line — تأكد من صلاحيات المستخدم على المشتريات")
        return report

    # 2) Candidates (by type/relation from the real schema — nothing assumed)
    cand = report["candidates"]
    # many2one AND many2many to users: some databases keep several buyers per order
    user_fields = pick(po, types={"many2one", "many2many"}, relation="res.users")
    technical = {"create_uid", "write_uid"}   # Odoo framework audit fields, never a buyer
    cand["po_buyer_fields"] = [
        {"name": n, "label": po[n].get("string"), "type": po[n].get("type"), "store": po[n].get("store", True)}
        for n in user_fields if n not in technical
    ]
    cand["po_technical_user_fields"] = [n for n in user_fields if n in technical]
    # Custom (Studio) fields whose label looks like a buyer, whatever they point to
    cand["po_custom_buyer_like_fields"] = [
        {"name": n, "label": f.get("string"), "type": f.get("type"), "relation": f.get("relation")}
        for n, f in sorted(po.items())
        if n.startswith("x_") and any(h in (f.get("string") or "").lower()
                                      for h in ("buyer", "purchaser", "representative", "مشتري", "مندوب"))
    ]
    cand["po_date_fields"] = [
        {"name": n, "label": po[n].get("string"), "type": po[n].get("type")}
        for n in pick(po, types={"date", "datetime"})
    ]
    cand["po_currency_fields"] = pick(po, types={"many2one"}, relation="res.currency")
    cand["po_state_fields"] = pick(po, types={"selection"}, name_has=("state",), label_has=("status",))
    cand["line_order_fields"] = pick(pol, types={"many2one"}, relation="purchase.order")
    cand["line_product_fields"] = pick(pol, types={"many2one"}, relation="product.product")
    cand["line_uom_fields"] = pick(pol, types={"many2one"}, relation="uom.uom")
    cand["line_price_fields"] = [
        {"name": n, "label": pol[n].get("string"), "type": pol[n].get("type")}
        for n in pick(pol, types={"float", "monetary"}, name_has=("price",), label_has=("price", "سعر"))
    ]
    cand["line_qty_fields"] = pick(pol, types={"float"}, name_has=("qty",), label_has=("quantity", "كمية"))
    cand["line_display_type_fields"] = pick(pol, types={"selection"}, name_has=("display_type",))
    cand["barcode_fields"] = {
        m: pick(fields[m], types={"char"}, name_has=("barcode",), label_has=("barcode", "باركود"))
        for m in ("product.product", "product.template", "product.packaging") if m in fields
    }

    for key in ("po_buyer_fields", "line_order_fields", "line_product_fields", "line_price_fields"):
        if not cand[key]:
            warn(f"لم يتم العثور على أي حقل مرشح لـ {key}")
    if len(cand["po_buyer_fields"]) > 1:
        warn("يوجد أكثر من حقل مستخدمين على طلب الشراء — لازم نحدد أيهم هو Buyer / Purchaser من التقرير")

    # 3) Sample of recent purchase orders and their lines
    def present(model_fields: dict, names: list[str]) -> list[str]:
        return [n for n in names if n in model_fields]

    order_field_names = present(po, ["name", "display_name"]) \
        + [f["name"] for f in cand["po_buyer_fields"] if f["store"]] \
        + [f["name"] for f in cand["po_custom_buyer_like_fields"]] \
        + [f["name"] for f in cand["po_date_fields"]] + cand["po_currency_fields"] + cand["po_state_fields"]
    order_field_names = list(dict.fromkeys(order_field_names))
    orders = client.search_read("purchase.order", [], order_field_names, limit=SAMPLE_ORDERS, order="id desc")
    report["sample"]["orders"] = orders

    lines: list[dict] = []
    if orders and cand["line_order_fields"]:
        order_link = cand["line_order_fields"][0]
        line_field_names = list(dict.fromkeys(
            [order_link] + cand["line_product_fields"] + cand["line_uom_fields"] + cand["line_qty_fields"]
            + [f["name"] for f in cand["line_price_fields"]] + cand["line_display_type_fields"]
            + present(pol, ["name", "sequence"])
        ))
        lines = client.search_read("purchase.order.line", [[order_link, "in", [o["id"] for o in orders]]],
                                   line_field_names, order="id")
    report["sample"]["lines"] = lines

    # 4) Analysis of the sample
    an = report["analysis"]
    an["sample_orders"] = len(orders)
    an["sample_lines"] = len(lines)
    for f in cand["po_state_fields"]:
        an[f"states__{f}"] = dict(Counter(str(o.get(f)) for o in orders))
    for f in cand["po_currency_fields"]:
        an[f"currencies__{f}"] = dict(Counter(m2o(o.get(f))[1] or "—" for o in orders))
    for f in cand["line_uom_fields"]:
        an[f"uoms__{f}"] = dict(Counter(m2o(line.get(f))[1] or "—" for line in lines))
    for f in cand["line_display_type_fields"]:
        an[f"display_types__{f}"] = dict(Counter(str(line.get(f)) for line in lines))

    if cand["line_order_fields"] and cand["line_product_fields"]:
        ol, pl = cand["line_order_fields"][0], cand["line_product_fields"][0]
        price_f = cand["line_price_fields"][0]["name"] if cand["line_price_fields"] else None
        groups: dict[tuple, list[dict]] = defaultdict(list)
        for line in lines:
            pid = m2o(line.get(pl))[0]
            if pid:
                groups[(m2o(line.get(ol))[0], pid)].append(line)
        multi = {k: v for k, v in groups.items() if len(v) > 1}
        an["orders_with_same_product_on_several_lines"] = len(multi)
        an["of_which_with_different_prices"] = sum(
            1 for v in multi.values() if price_f and len({line.get(price_f) for line in v}) > 1)
        an["examples_same_product_several_lines"] = [
            {"order": m2o(v[0].get(ol))[1], "product": m2o(v[0].get(pl))[1],
             "prices": [line.get(price_f) for line in v] if price_f else None}
            for v in list(multi.values())[:10]
        ]

    # 5) Who acts as buyer (over the most recent orders), per candidate field
    all_users = client.search_read("res.users", [["active", "in", [True, False]]], ["name", "login", "active"],
                                   limit=BUYER_SCAN_LIMIT)
    user_names = {u["id"]: u.get("name") for u in all_users}
    buyers_by_field: dict[str, list[dict]] = {}
    seen_in: dict[int, list[str]] = defaultdict(list)
    for c in cand["po_buyer_fields"]:
        f = c["name"]
        if not c["store"]:
            continue   # computed, not stored (e.g. activity user): not a buyer record
        rows = client.search_read("purchase.order", [[f, "!=", False]], [f], limit=BUYER_SCAN_LIMIT, order="id desc")
        counts: Counter = Counter()
        several = 0
        for r in rows:
            v = r.get(f)
            if c["type"] == "many2many":
                ids = [i for i in (v or []) if isinstance(i, int)]
            else:
                uid, name = m2o(v)
                ids = [uid] if uid else []
                if uid and name:
                    user_names.setdefault(uid, name)
            several += len(ids) > 1
            counts.update(ids)
        buyers_by_field[f] = [{"user_id": uid, "name": user_names.get(uid), "orders": n}
                              for uid, n in counts.most_common()]
        for uid in counts:
            seen_in[uid].append(f)
        an[f"orders_scanned__{f}"] = len(rows)
        an[f"orders_with_several_buyers__{f}"] = several
    an["buyers_by_field"] = buyers_by_field
    an["buyer_scan_limit"] = BUYER_SCAN_LIMIT

    # Custom buyer-like fields: how often are they filled, and with what
    for c in cand["po_custom_buyer_like_fields"]:
        f = c["name"]
        filled = client.call("purchase.order", "search_count", domain=[[f, "!=", False]])
        sample = [o.get(f) for o in orders if o.get(f)][:5]
        an[f"custom_field__{f}"] = {"filled_orders": filled, "sample_values": sample}

    # 6) Suggested matches: Noon team names ↔ ALL Odoo users (for human approval)
    matching = {}
    for team_name in team_names:
        tn = normalize_name(team_name)
        scored = sorted(
            ({"user_id": uid, "odoo_name": name, "seen_as_buyer_in": seen_in.get(uid, []),
              "score": round(difflib.SequenceMatcher(None, tn, normalize_name(name or "")).ratio(), 2)}
             for uid, name in user_names.items()),
            key=lambda x: -x["score"])
        matching[team_name] = {
            "exact": [s for s in scored if s["score"] == 1.0],
            "suggestions": [s for s in scored if 0.5 <= s["score"] < 1.0][:3],
        }
    report["team_matching"] = matching
    unmatched = [n for n, m in matching.items() if not m["exact"]]
    if unmatched:
        warn("أسماء من فريق Noon بدون تطابق تام مع مستخدمي Odoo (تحتاج ربط يدوي): " + "، ".join(unmatched))

    # 7) Barcodes in Odoo
    bc = {}
    for model, bfields in cand["barcode_fields"].items():
        for f in bfields:
            if not fields[model][f].get("store", True):
                continue
            total = client.call(model, "search_count", domain=[])
            with_bc = client.call(model, "search_count", domain=[[f, "!=", False]])
            rows = client.search_read(model, [[f, "!=", False]], [f], limit=BARCODE_SCAN_LIMIT)
            dup = {k: n for k, n in Counter(r.get(f) for r in rows).items() if n > 1}
            bc[f"{model}.{f}"] = {"records": total, "with_barcode": with_bc,
                                  "duplicate_barcodes": len(dup), "duplicate_examples": list(dup)[:10]}
    an["barcodes"] = bc
    an["note_archived"] = "العدّ يشمل السجلات النشطة فقط (Odoo يستبعد المؤرشف افتراضيًا)"

    # 8) transfers showroom ↔ Noon Shop Store (stagnation needs the last inbound date) — never stops the report
    from .odoo_transfers import discover_transfers
    try:
        report["transfers"] = discover_transfers(client)
    except OdooError as exc:
        report["transfers"] = {"warnings": [f"تعذر فحص التحويلات: {str(exc)[:200]}"]}
    return report


# ---------------------------------------------------------------------------- summary
def render_summary(report: dict[str, Any]) -> str:
    """Structural summary (no prices, no vendors) — safe for the GitHub job summary."""
    o = report["odoo"]
    c = report.get("candidates", {})
    a = report.get("analysis", {})
    out = [
        "# تقرير فحص Odoo",
        "",
        f"- الإصدار: **{o.get('server_version')}** — البروتوكول: **{o.get('protocol')}**",
        f"- التاريخ: {report['generated_at']}",
        "",
        "## الموديلات",
    ]
    for m, info in report["models"].items():
        out.append(f"- `{m}`: " + (f"{len(info['fields'])} حقل" if info["available"] else f"غير متاح ({info['error']})"))
    out += ["", "## الحقول المرشحة"]
    for key, val in c.items():
        out.append(f"- **{key}**: `{json.dumps(val, ensure_ascii=False)}`")
    out += ["", "## التحليل (عينة)"]
    for key, val in a.items():
        if key.startswith("examples_") or key == "buyers_by_field":
            continue
        out.append(f"- **{key}**: `{json.dumps(val, ensure_ascii=False)}`")
    if a.get("buyers_by_field"):
        out += ["", "## المستخدمون في حقول المشتري"]
        for f, lst in a["buyers_by_field"].items():
            out.append(f"- `{f}`: " + "، ".join(f"{b['name']} (#{b['user_id']}: {b['orders']})" for b in lst[:20]))
    if report.get("team_matching"):
        out += ["", "## مطابقة فريق Noon"]
        for name, m in report["team_matching"].items():
            exact = "، ".join(f"{s['odoo_name']} (#{s['user_id']}, {'/'.join(s['seen_as_buyer_in']) or 'ليس مشتريًا'})"
                             for s in m["exact"]) or "—"
            sugg = "، ".join(f"{s['odoo_name']} (#{s['user_id']}, {s['score']})" for s in m["suggestions"]) or "—"
            out.append(f"- {name}: تطابق تام: {exact} | اقتراحات: {sugg}")
    if report.get("transfers"):
        from .odoo_transfers import render_transfers
        out += render_transfers(report["transfers"])
    if report["warnings"]:
        out += ["", "## تنبيهات"] + [f"- ⚠️ {w}" for w in report["warnings"]]
    return "\n".join(out) + "\n"


# ---------------------------------------------------------------------------- entry point
def main() -> int:
    from . import config, db

    try:
        client = OdooClient(config.odoo_config()).connect()
        dsn = config.database_url()
        team = db.load_team_names(dsn)
        report = discover(client, team)
        summary = render_summary(report)
        report_id = db.save_discovery_report(dsn, report, summary)
    except (OdooError, config.ConfigError) as exc:
        print(f"❌ {exc}", file=sys.stderr)
        return 1
    except db.DatabaseError as exc:
        print(f"❌ {exc}", file=sys.stderr)
        return 1

    step_summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if step_summary:
        with open(step_summary, "a", encoding="utf-8") as fh:
            fh.write(summary + f"\n\nالتقرير الكامل محفوظ في Supabase (odoo_discovery_reports #{report_id}).\n")
    print(summary)
    print(f"✅ التقرير الكامل محفوظ في قاعدة البيانات برقم {report_id}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
