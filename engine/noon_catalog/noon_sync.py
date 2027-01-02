"""Daily Noon sync (read-only from Noon).

Every day: the live catalog (offers: price, sale price + dates, active, status), sales + visitors + Buy Box,
FBN stock, orders and per-item fees. Each report is requested one after the other (Noon allows one export
of a type at a time and limits how many are made). A report that fails is written down and the others go on.

Rules (owner decisions 2026-11-30): never the barcode from Noon; an existing product is never added again;
only what differs is recorded in the product's history; nothing is deleted.

Run: python -m noon_catalog.noon_sync   (GitHub Actions, daily)
"""
from __future__ import annotations

import csv
import datetime as dt
import hashlib
import io
import json
import os
import re
import sys
import time
from typing import Any, Callable

from .noon_client import NoonClient, NoonCredentials, NoonError
from .noon_discovery import DONE, FAILED, read_table

COUNTRY = "sa"
CONTENT_CHECKS_PER_RUN = 400   # Noon's content check for live products too: each one about once a week
TYPE_READS_PER_RUN = 1600  # Content API reads per run for the product type + picture; only products not read yet, so it drops to the new ones
LISTING_MAX_MINUTES = 75   # time limit of the "on Noon" check (all ~1,900 products take well under it)
SAVE_EVERY = 200           # "on Noon" results are saved every 200 products
CATALOG_MIN_WAIT_S = 900   # the catalog report is asked for first and picked up last: at least 15 more minutes
NOT_LIVE_DAYS = 365        # a product that isn't live is brought in if it sold / had FBN stock within this many days
NOT_LIVE_WAIT_S = 1500     # Noon's report of the not-live products (~42,000 rows for شوب) takes long to prepare
RUN_BUDGET_MIN = 110       # the whole daily run (GitHub stops it at 120); the catalog report gets what is left


class ExportFailed(RuntimeError):
    pass


def start_export(client: NoonClient, code: str, params: dict,
                 sleep: Callable[[float], None] = time.sleep, tries: int = 6) -> str:
    """Ask Noon to prepare one report → its export code. Waits while Noon is busy / rate-limited."""
    attempts = 0
    while True:
        try:
            return client.create_export(code, params)
        except NoonError as exc:
            msg = str(exc)
            attempts += 1
            if ("already running" in msg or "Ratelimit" in msg) and attempts < tries:
                sleep(60 if "Ratelimit" in msg else 30)
                continue
            raise ExportFailed(msg[:300]) from None


def read_since(data: bytes, column: str, since: str) -> tuple[list[str], list[list[str]]]:
    """(header, rows) of a big CSV report, keeping only the rows whose day in `column` is `since` or later: the
    ledger reports hold the whole history (the sold pieces alone ~400,000 rows) and take no dates."""
    if data[:2] == b"PK":
        _, header, rows = read_table(data)
        source = iter(rows)
    else:
        source = csv.reader(io.TextIOWrapper(io.BytesIO(data), encoding="utf-8-sig", errors="replace", newline=""))
        header = next(source, [])
    if not header:
        return [], []
    if column not in header:
        raise ExportFailed(f"التقرير مافيهوش عمود {column}")
    i = header.index(column)
    return header, [r for r in source if len(r) > i and r[i][:10] >= since]


def wait_export(client: NoonClient, export_code: str, timeout_s: int = 1200, poll_s: int = 10,
                sleep: Callable[[float], None] = time.sleep,
                since: tuple[str, str] | None = None) -> tuple[list[str], list[list[str]]]:
    """Wait for a report Noon is preparing, then download it → (header, rows); since = (column, day): see read_since."""
    status = "?"
    for _ in range(max(1, int(timeout_s // poll_s))):
        sleep(poll_s)
        try:
            st = client.export_status(export_code)
        except NoonError:  # a status check that fails once is asked again next time
            continue
        status = str(st.get("export_status", "")).upper() or status
        if status in DONE or st.get("download_url"):
            data = client.download(st["download_url"])
            if since:
                return read_since(data, *since)
            _, header, rows = read_table(data)
            return header, rows
        if status in FAILED:
            raise ExportFailed(f"حالة التقرير في نون: {status} ({export_code})")
    raise ExportFailed(f"التقرير ماخلصش في الوقت المحدد — آخر حالة من نون: {status} ({export_code})")


def run_export(client: NoonClient, code: str, params: dict, timeout_s: int = 1200, poll_s: int = 10,
               sleep: Callable[[float], None] = time.sleep,
               since: tuple[str, str] | None = None) -> tuple[list[str], list[list[str]]]:
    """Create one export, wait for it, download it → (header, rows)."""
    return wait_export(client, start_export(client, code, params, sleep), timeout_s, poll_s, sleep, since)


TEXT_COLUMNS = ("noon_title", "Product_Title", "Title", "title")


def repair_rows(header: list[str], rows: list[list[str]]) -> tuple[list[list[str]], int]:
    """Noon sometimes writes a quote inside a product name without escaping it (4" x 4"), which splits the name
    into extra fields and shifts every column after it. Such a row has more fields than the header: the extra
    fields belong to the name, so they are joined back into it. A row that can't be put right is left out
    (and counted) instead of being read with shifted columns."""
    text_idx = next((header.index(c) for c in TEXT_COLUMNS if c in header), None)
    out, bad = [], 0
    for r in rows:
        extra = len(r) - len(header)
        if extra <= 0:
            out.append(r)
        elif text_idx is not None:
            out.append(r[:text_idx] + [",".join(r[text_idx:text_idx + extra + 1])] + r[text_idx + extra + 1:])
        else:
            bad += 1
    return out, bad


def as_dicts(header: list[str], rows: list[list[str]], bad: list[int] | None = None) -> list[dict[str, str]]:
    rows, n_bad = repair_rows(header, rows)
    if bad is not None:
        bad.append(n_bad)
    return [{h: (r[i] if i < len(r) else "") for i, h in enumerate(header)} for r in rows]


def _num(x: Any) -> float:
    try:
        return float(str(x).replace(",", "").strip() or 0)
    except ValueError:
        return 0.0


def pick(row: dict[str, str], *names: str) -> str:
    """First non-empty value among the column names (Noon's headers differ in case between reports)."""
    low = {k.lower(): v for k, v in row.items()}
    for n in names:
        v = low.get(n.lower())
        if v not in (None, ""):
            return v
    return ""


# ---------------------------------------------------------------------------- report → rows for the DB
def catalog_rows(records: list[dict], sku_col: str) -> list[dict]:
    return [{
        "sku": r.get(sku_col, ""), "partner_sku": pick(r, "partner_sku"), "title": pick(r, "noon_title"),
        "brand": pick(r, "noon_brand", "brand_code"), "family": pick(r, "family_code", "family"),
        "price": pick(r, "price"), "sale_price": pick(r, "sale_price"), "sale_start": pick(r, "sale_start_date"),
        "sale_end": pick(r, "sale_end_date"), "active_price": pick(r, "active_price"), "is_active": pick(r, "is_active"),
        "noon_status": pick(r, "noon_status"), "stock_fbn_net": pick(r, "stock_fbn_net"),
    } for r in records]


def choose_sku_column(records: list[dict], known: set[str]) -> tuple[str | None, float]:
    """Which catalog column holds the same SKU as products.sku (checked against our data, never assumed)."""
    best, best_share = None, 0.0
    if not records:
        return None, 0.0
    for col in ("sku_child", "sku", "psku_code"):
        if col not in records[0]:
            continue
        vals = [r[col].strip().upper() for r in records if r.get(col)]
        share = sum(v in known for v in vals) / len(vals) if vals else 0.0
        if share > best_share:
            best, best_share = col, share
    if best is None and not known:
        # a new account's first sync: nothing to check against yet — Noon's child SKU is the SKU the catalog uses
        best = next((c for c in ("sku_child", "sku", "psku_code") if c in records[0]), None)
    return best, best_share


def sales_rows(records: list[dict]) -> list[dict]:
    return [{
        "sku": pick(r, "SKU"), "day": pick(r, "Visit_Date"), "partner_sku": pick(r, "Partner_SKU"),
        "your_visitors": pick(r, "Your_Visitors"), "total_visitors": pick(r, "Total_Visitors"),
        "gross_units": pick(r, "Gross_Units"), "shipped_units": pick(r, "Shipped_Units"),
        "cancelled_units": pick(r, "Cancelled_Units"), "revenue_shipped": pick(r, "Revenue_Shipped"),
        "buy_box_pct": pick(r, "Buy_Box_Visitor_Percentage"), "conversion_pct": pick(r, "Conversion_Visitors_Percentage"),
    } for r in records]


def stock_rows(records: list[dict]) -> list[dict]:
    """FBN detail report has one line per warehouse/batch → total per SKU."""
    out: dict[str, dict] = {}
    for r in records:
        sku = pick(r, "sku").strip()
        if not sku:
            continue
        try:
            qty = int(float(pick(r, "qty") or 0))
        except ValueError:
            qty = 0
        e = out.setdefault(sku.upper(), {"sku": sku, "qty": 0, "wh": set(), "types": {}})
        e["qty"] += qty
        if pick(r, "warehouse_code"):
            e["wh"].add(pick(r, "warehouse_code"))
        kind = (pick(r, "inventory_type") or "").strip() or "?"   # Noon's label: sellable, or why it can't be sold
        e["types"][kind] = e["types"].get(kind, 0) + qty
    return [{"sku": e["sku"], "qty": e["qty"], "warehouses": len(e["wh"]), "types": e["types"]} for e in out.values()]


def inventory_type_totals(data: list[dict]) -> dict[str, int]:
    """Noon's inventory-type labels with their total pieces (labels only, for the run summary)."""
    tot: dict[str, int] = {}
    for e in data:
        for k, v in (e.get("types") or {}).items():
            tot[k] = tot.get(k, 0) + int(v)
    return dict(sorted(tot.items(), key=lambda kv: -kv[1]))


def order_rows(records: list[dict]) -> list[dict]:
    keys = ["item_nr", "order_nr", "sku", "warehouse_code", "item_status", "order_placed_at", "delivered_at",
            "is_fulfilled_by_noon"]
    return [{k: pick(r, k) for k in keys} for r in records]


LEDGER_KINDS = ("inbound", "customer_return")   # what «متابعة الحساب» needs from Noon's FBN inventory ledger (0142)


def ledger_rows(records: list[dict]) -> list[dict]:
    """FBN inventory ledger (detailed view): one line per movement; inbound carries the ASN in reference_nr."""
    return [{"day": pick(r, "transaction_date"), "reference_nr": pick(r, "reference_nr"), "warehouse": pick(r, "warehouse_code"),
             "sku": pick(r, "sku"), "partner_sku": pick(r, "partner_sku"), "barcode": pick(r, "partner_barcode"),
             "qty": pick(r, "quantity_delta")} for r in records if pick(r, "transaction_date")]


# ---- «مطابقة نون» (0143)
def _bc(barcode: str, sku: str) -> str:
    """The key products are matched by: Noon's barcode (a product's SKU can change), else its SKU."""
    return barcode.strip().upper() or f"SKU:{sku.strip().upper()}"


def stock_move_rows(records: list[dict], before: str) -> list[dict]:
    """FBN ledger, daily summary → one line per day and product, for the days before `before` (today isn't over yet).
    The report has no column for liquidation: it is what is left between the opening and the closing stock."""
    out: dict[tuple[str, str], dict] = {}
    for r in records:
        day, sku = r["date"][:10], r.get("sku", "").strip()
        if day >= before or not (sku or r.get("partner_barcode", "").strip()):
            continue
        q = {k[:-9]: int(_num(v)) for k, v in r.items() if k.endswith("_quantity")}
        known = sum(v for k, v in q.items() if k not in ("opening", "closing"))
        move = {"inbound": q.get("inbound", 0), "outbound": q.get("customer_outbound", 0),
                "customer_return": q.get("customer_return", 0), "vendor_return": q.get("vendor_return", 0),
                "liquidation": q.get("disposal", 0) + q["closing"] - q["opening"] - known,
                "transfer": q.get("transfer_in", 0) + q.get("transfer_out", 0),
                "lost": q.get("lost", 0), "found": q.get("found", 0),
                "other": q.get("damaged", 0) + q.get("other", 0)}
        if not any(move.values()):
            continue
        bc = _bc(r.get("partner_barcode", ""), sku)
        e = out.setdefault((day, bc), {"day": day, "barcode": bc, "sku": sku, **dict.fromkeys(move, 0)})
        e["sku"] = sku or e["sku"]
        for k, v in move.items():
            e[k] += v
    return list(out.values())


def recon_stock_rows(records: list[dict]) -> list[dict]:
    """FBN detail report → pieces per product (every condition; lines without a SKU are pallets, not stock)."""
    out: dict[str, dict] = {}
    for r in records:
        sku = pick(r, "sku").strip()
        if not sku:
            continue
        bc = _bc(pick(r, "pbarcode_canonical", "barcode"), sku)
        e = out.setdefault(bc, {"barcode": bc, "sku": sku, "title": pick(r, "title"), "qty": 0})
        e["qty"] += int(_num(pick(r, "qty")))
    return list(out.values())


def outbound_rows(records: list[dict], before: str) -> list[dict]:
    """Sold pieces that left the warehouse; the ledger writes the finance report's Item Nr with -P1 after it."""
    return [{"item_nr": re.sub(r"-P\d+$", "", r["reference_nr"].strip()), "day": r["transaction_date"][:10],
             "sku": r["sku"].strip(), "barcode": _bc(r["partner_barcode"], r["sku"])}
            for r in records if r["transaction_date"][:10] < before]


STATEMENT_COLUMNS = {
    "net_proceeds": ("Net Proceeds",), "referral_fee": ("Referral Fee including VAT",),
    "fulfillment_fee": ("Fullfilment & Logistics Fees including VAT", "Fulfillment & Logistics Fees including VAT"),
    "shipping_credits": ("Shipping Credits including VAT",), "other_order_fees": ("Other Order Fees including VAT",),
    "order_subsidies": ("Order Subsidies including VAT",), "non_order_fees": ("Non-Order Fees including VAT",),
    "non_order_subsidies": ("Non-Order Subsidies including VAT",), "others": ("Others including VAT",), "total": ("Total",)}


def statement_rows(records: list[dict]) -> list[dict]:
    """Every line of the finance report, also those without an item (bank transfers, ads), summed by statement and type."""
    out: dict[tuple[str, str], dict] = {}
    for r in records:
        ref, kind, day = pick(r, "Reference Nr").strip(), pick(r, "Transaction Type"), pick(r, "Transaction Date")[:10]
        if not ref or not kind or not day:
            continue
        e = out.setdefault((ref, kind), {"reference_nr": ref, "transaction_type": kind, "day": day, "lines": 0,
                                         **dict.fromkeys(STATEMENT_COLUMNS, 0.0)})
        e["lines"] += 1
        for k, names in STATEMENT_COLUMNS.items():
            e[k] += _num(pick(r, *names))
    return [{k: round(v, 2) if isinstance(v, float) else v for k, v in e.items()} for e in out.values()]


def fee_rows(records: list[dict]) -> list[dict]:
    return [{
        "reference_nr": pick(r, "Reference Nr"), "item_nr": pick(r, "Item Nr"),
        "transaction_type": pick(r, "Transaction Type"), "order_nr": pick(r, "Order Nr"), "sku": pick(r, "SKUs"),
        "order_date": pick(r, "Order Date"), "transaction_date": pick(r, "Transaction Date"),
        "net_proceeds": pick(r, "Net Proceeds"), "referral_fee": pick(r, "Referral Fee including VAT"),
        "fulfillment_fee": pick(r, "Fullfilment & Logistics Fees including VAT", "Fulfillment & Logistics Fees including VAT"),
        "shipping_credits": pick(r, "Shipping Credits including VAT"),
        "other_order_fees": pick(r, "Other Order Fees including VAT"),
        "order_subsidies": pick(r, "Order Subsidies including VAT"),
        "non_order_fees": pick(r, "Non-Order Fees including VAT"), "total": pick(r, "Total"),
    } for r in records]


# ---------------------------------------------------------------------------- live on Noon or not, and why
QC_TEXT = {"QC_STATUS_REJECTED": "مرفوض", "QC_STATUS_PENDING": "لسه بيتراجع", "QC_STATUS_APPROVED": "مقبول",
           "QC_STATUS_NOT_ELIGIBLE": "مش جاهز للمراجعة"}


def content_summary(c: dict) -> dict:
    """Noon's content check in short: overall, QC, completeness and every problem Noon names (as Noon wrote it)."""
    problems: list[str] = []
    qc: dict[str, str] = {}
    completeness: dict[str, str] = {}
    overall = "inactive"
    for st in c.get("statuses") or []:
        lang = str(st.get("language", "")).replace("LANGUAGE_", "").lower() or "-"
        q = st.get("qc") or {}
        cont = st.get("content") or {}
        if st.get("overall_status") == "OVERALL_STATUS_ACTIVE":
            overall = "active"
        if q.get("status"):
            qc[lang] = QC_TEXT.get(q["status"], q["status"])
        if cont.get("completeness"):
            completeness[lang] = cont["completeness"]
        if q.get("status") == "QC_STATUS_REJECTED":
            problems += [f"QC مرفوض: {r}" for r in q.get("rejection_reasons") or []] or ["QC مرفوض"]
            if q.get("comment"):
                problems.append(f"تعليق QC: {q['comment']}")
        elif q.get("status") == "QC_STATUS_PENDING":
            problems.append("QC لسه بيتراجع")
        problems += [f"خانة ناقصة: {a}" for a in cont.get("missing_attributes") or []]
        problems += [f"خانة قيمتها غلط: {a}" for a in cont.get("invalid_attributes") or []]
        problems += [f"{e.get('code')}: {e.get('message')}" for e in st.get("errors") or [] if e.get("code") or e.get("message")]
    for img in c.get("images") or []:
        for i in img.get("issues") or []:
            problems.append(f"صورة {img.get('sort')}: {i.get('code')} {i.get('message') or ''}".strip())
    seen: list[str] = []
    for x in problems:
        if x not in seen:
            seen.append(x)
    return {"overall": overall, "qc": qc, "completeness": completeness, "problems": seen[:40]}


def content_image(c: Any) -> str | None:
    """The product's main picture from Noon's content: the visible image with the lowest sort (a valid one first)."""
    imgs = [i for i in (c.get("images") or []) if isinstance(c, dict) and isinstance(i, dict)
            and str(i.get("url") or "").startswith("https://")
            and i.get("visibility") != "VISIBILITY_STATUS_HIDDEN"] if isinstance(c, dict) else []
    if not imgs:
        return None
    imgs.sort(key=lambda i: (i.get("review_status") == "REVIEW_STATUS_INVALID", int(i.get("sort") or 0)))
    url = str(imgs[0]["url"]).strip()
    return url if len(url) <= 1000 else None


def content_parent(noon_sku: str) -> str:
    """Noon's Content API wants the parent SKU: the product SKU without its "-1" ending (checked 2026-12-01:
    Z7CBF76C85F1D51DBBDE1Z-1 → Z7CBF76C85F1D51DBBDE1Z)."""
    return re.sub(r"-\d+$", "", noon_sku.strip())


def content_type(c: Any) -> dict[str, str]:
    """product_type / product_subtype from Noon's content: attributes = {code: {"values": [{"value": ...}]}}
    (also as a plain key, or as an attribute code + value)."""
    found: dict[str, str] = {}
    attrs = c.get("attributes") if isinstance(c, dict) else None
    if isinstance(attrs, dict):
        for key in ("product_type", "product_subtype", "family", "brand"):
            vals = (attrs.get(key) or {}).get("values") if isinstance(attrs.get(key), dict) else None
            if vals and isinstance(vals, list) and isinstance(vals[0], dict) and str(vals[0].get("value") or "").strip():
                found[key] = str(vals[0]["value"]).strip()

    def walk(x: Any) -> None:
        if isinstance(x, dict):
            for key in ("product_type", "product_subtype"):
                v = x.get(key)
                if isinstance(v, str) and v.strip() and key not in found:
                    found[key] = v.strip()
            name = next((x.get(k) for k in ("code", "name", "attribute", "attribute_code", "key")
                         if isinstance(x.get(k), str)), None)
            if name in ("product_type", "product_subtype") and name not in found:
                v = x.get("value")
                if isinstance(v, list) and v:
                    v = v[0]
                if isinstance(v, dict):
                    v = v.get("value") or v.get("code") or v.get("name")
                if isinstance(v, str) and v.strip():
                    found[name] = v.strip()
            for v in x.values():
                walk(v)
        elif isinstance(x, list):
            for v in x:
                walk(v)

    walk(c)
    return found


def content_unavailable(exc: Exception) -> bool:
    """Noon keeps content only for products we created (Z…); for others it answers INVALID_ARGUMENT."""
    return " 400" in str(exc) and "INVALID_ARGUMENT" in str(exc)


TITLE_KEYS = ("product_title", "title", "name", "product_name", "title_en")


def content_print(c: Any) -> dict[str, Any] | None:
    """A fingerprint of the product's content on Noon (0097): the attributes (title, description, every value) and the
    pictures (url, order, hidden or not). Noon's review status, QC and errors are left out, so the print changes only
    when somebody edits the product. A submitted content / images task whose print didn't change goes back."""
    if not isinstance(c, dict) or not (c.get("attributes") or c.get("images")):
        return None
    pics = sorted(((str(i.get("url") or ""), int(i.get("sort") or 0), str(i.get("visibility") or ""))
                   for i in c.get("images") or [] if isinstance(i, dict)), key=lambda x: (x[1], x[0]))
    body = json.dumps({"attributes": c.get("attributes"), "images": pics}, sort_keys=True, ensure_ascii=False, default=str)
    attrs = c.get("attributes")
    title = None
    if isinstance(attrs, dict):
        for k in TITLE_KEYS:
            v = attrs.get(k)
            if isinstance(v, dict):
                vals = v.get("values")
                v = vals[0].get("value") if isinstance(vals, list) and vals and isinstance(vals[0], dict) else v.get("value")
            if isinstance(v, str) and v.strip():
                title = v.strip()
                break
    elif isinstance(attrs, list):
        for a in attrs:
            if isinstance(a, dict) and a.get("code") in TITLE_KEYS and isinstance(a.get("value"), str) and a["value"].strip():
                title = a["value"].strip()
                break
    visible = [p for p in pics if p[0] and p[2] != "VISIBILITY_STATUS_HIDDEN"]
    return {"print": hashlib.sha256(body.encode("utf-8")).hexdigest(), "title": title[:300] if title else None,
            "image_count": len(visible), "attr_count": len(attrs) if isinstance(attrs, (dict, list)) else 0}


def size_info_rows(records: list[dict]) -> list[dict]:
    """Shipment size Noon uses for FBN fees (FBN detail report), one line per SKU."""
    out: dict[str, dict] = {}
    for r in records:
        sku = pick(r, "sku").strip()
        if not sku:
            continue
        e = out.setdefault(sku.upper(), {"sku": sku})
        for key, col in (("size_class", "size_classification"), ("volumetric_weight", "volumetric_weight"),
                         ("longest_side", "longest_side"), ("median_side", "median_side"),
                         ("shortest_side", "shortest_side"), ("family", "family"), ("brand", "brand")):
            if not e.get(key) and pick(r, col):
                e[key] = pick(r, col)
    return [e for e in out.values() if e.get("size_class") or e.get("volumetric_weight")]


def listing_record(sku: str | None, partner_sku: str, data: dict) -> dict:
    rec: dict[str, Any] = {"partner_sku": partner_sku, "sku": sku, "noon_sku": data.get("sku"),
                           "title": data.get("title"), "brand": data.get("brand")}
    offer = next((o for o in data.get("offers") or [] if str(o.get("country_code", "")).lower() == COUNTRY), None)
    if offer is None:
        rec["error"] = "مالوش عرض في السعودية على نون"
        return rec
    price = offer.get("price") or {}
    rec.update(live=bool(offer.get("live_status")), is_active=offer.get("is_active"), net_stock=offer.get("active_net_stock"),
               price=price.get("amount") if isinstance(price, dict) else None,
               issues=[{"reason": i.get("reason"), "subreason": i.get("subreason"), "description": i.get("description")}
                       for i in offer.get("offer_issues") or []])
    return rec


def check_listings(client, store: "NoonStore", run: int, day: dt.date, sleep: Callable[[float], None] = time.sleep,
                   pause: float = 0.05, clock: Callable[[], float] = time.monotonic,
                   max_minutes: float = LISTING_MAX_MINUTES, only_new: bool = False,
                   only_sku: str | None = None) -> dict[str, Any]:
    """Every product of the site (by Partner SKU), live or not: Noon's offer status + reasons, and for the ones that
    are not live, Noon's content check (QC, missing attributes, brand / content errors).

    Owner rule (2026-11-30): EVERY product is asked EVERY sync — stock or the catalog report don't prove a product
    is still live (it can stop suddenly, and unmoved stock may itself be the sign). Products with a problem (and
    never-checked ones) go first, so a fixed problem shows up as fixed in the product history the next day.
    Results are saved every SAVE_EVERY products; if the time runs out, the next run starts with what was left.
    Partner SKUs with "/" (Noon's Offer API answers 404 to them in any form): active or not from Noon's Pricing API
    and stock from the FBN report, i.e. Noon's two reasons "Inactive SKU" / "Stock Issues"."""
    # submitted content / images tasks waiting for Noon's content to be read again (0097): first, content read even if live
    wanted = store.print_wanted()
    pairs = store.conn.execute("""
        with site as (
          select p.sku, btrim(p.partner_sku) psku from public.products p where coalesce(btrim(p.partner_sku), '') <> ''
          union all
          select o.sku, btrim(o.partner_sku) from public.noon_offers o
           where coalesce(btrim(o.partner_sku), '') <> ''
             and not exists (select 1 from public.products p where upper(p.partner_sku) = upper(o.partner_sku)))
        select s.sku, s.psku
          from site s
          left join public.noon_listing_status l on upper(l.partner_sku) = upper(s.psku)
         where (not %s or l.partner_sku is null) and (%s::text is null or upper(s.sku) = upper(%s::text))
         order by (upper(s.psku) = any (%s)) desc, (l.error is not null or l.live is not true) desc, (l.partner_sku is null) desc,
                  l.checked_at nulls first, 2""", (only_new, only_sku, only_sku, sorted(wanted))).fetchall()
    without = store.call("select count(*) from public.products where coalesce(btrim(partner_sku), '') = ''")
    typed = {r[0].upper() for r in store.conn.execute(
        "select sku from public.noon_product_info where product_type is not null").fetchall()}
    # a product whose type is known but has no picture yet is read once more for its picture
    pictured = {r[0].upper() for r in store.conn.execute(
        "select sku from public.noon_product_images where url is not null or updated_at > now() - interval '30 days'").fetchall()}
    pictured_before = len(pictured)
    images: list[dict] = []
    checked = {r[0].upper() for r in store.conn.execute(
        "select partner_sku from public.noon_content_checks where checked_at > now() - interval '7 days'").fetchall()}
    checks: list[dict] = []
    prints: list[dict] = []
    check_reads = 0
    slash: list[tuple[str | None, str]] = []
    stop_at = clock() + max_minutes * 60
    done: set[str] = set()
    rows: list[dict] = []
    info: list[dict] = []
    type_reads = 0
    ok = denied = 0
    total: dict[str, Any] = {"rows": 0, "new": 0, "live": 0, "not_live": 0, "errors": 0}
    extra = {"slash_direct": 0, "slash_from_pricing": 0, "content_not_ours": 0, "left_for_next_run": 0, "content_prints": 0}

    def ask(fn, *args):
        for attempt in range(4):
            try:
                return fn(*args)
            except NoonError as exc:
                if ("429" in str(exc) or "Ratelimit" in str(exc)) and attempt < 3:
                    sleep(20 * (attempt + 1))
                    continue
                raise

    def flush():
        if rows:
            part = store.call("select public.apply_noon_listing(%s, %s, %s::jsonb)", run, day, store.j(rows))
            for k in total:
                total[k] += int(part.get(k, 0))
            rows.clear()
        if info:
            store.call("select public.apply_noon_product_info(%s::jsonb)", store.j(info))
            info.clear()
        if images:
            store.call("select public.apply_noon_product_images(%s::jsonb)", store.j(images))
            images.clear()
        if checks:
            store.call("select public.apply_noon_content_checks(%s::jsonb)", store.j(checks))
            checks.clear()
        if prints:
            store.call("select public.apply_noon_content_prints(%s::jsonb)", store.j(prints))
            prints.clear()
        store.conn.commit()

    def offers_of(psku: str) -> dict:
        """Noon's Offer API; a Partner SKU with "/" (e.g. 8700216564489/88) is sent encoded first, then as is.
        Only an answer for the same Partner SKU is accepted."""
        try:
            return ask(client.product_offers, psku)
        except NoonError as exc:
            if "/" not in psku or " 404" not in str(exc):
                raise
        data = ask(client.product_offers, psku, True)
        got = str((data or {}).get("partner_sku") or psku)
        if got.strip().upper() != psku.upper():
            raise NoonError(f"نون رد بخطأ 404: رجّع Partner SKU تاني ({got[:60]})")
        extra["slash_direct"] += 1
        return data

    for sku, psku in pairs:
        if psku.upper() in done:
            continue
        done.add(psku.upper())
        if clock() >= stop_at:
            extra["left_for_next_run"] += 1
            continue
        try:
            data = offers_of(psku)
        except NoonError as exc:
            msg = str(exc)
            if " 404" in msg and "/" in psku:
                slash.append((sku, psku))  # Noon's Offer API can't read it → active + stock below
            elif " 404" in msg:
                rows.append({"partner_sku": psku, "sku": sku, "error": "نون مش لاقي الـ Partner SKU ده"})
            elif " 401" in msg or " 403" in msg:
                denied += 1
                if not ok and denied >= 3:
                    raise ExportFailed("مفتاح نون مالوش صلاحية على Offer API (حالة المنتج وأسباب المشكلة) — "
                                       "محتاج تفعيلها للمفتاح من Noon Developer Portal") from None
                rows.append({"partner_sku": psku, "sku": sku, "error": msg[:200]})
            else:
                rows.append({"partner_sku": psku, "sku": sku, "error": msg[:200]})
            if len(rows) >= SAVE_EVERY:
                flush()
            continue
        ok += 1
        rec = listing_record(sku, psku, data if isinstance(data, dict) else {})
        not_live = rec.get("live") is False
        # product type (for the pricing category) is read once per product, a few hundred a day
        want_type = (bool(sku) and (sku.upper() not in typed or sku.upper() not in pictured)
                     and type_reads < TYPE_READS_PER_RUN)
        want_check = (not not_live and psku.upper() not in checked and check_reads < CONTENT_CHECKS_PER_RUN)
        want_print = psku.upper() in wanted
        if rec.get("noon_sku") and (not_live or want_type or want_check or want_print):
            try:
                content = ask(client.product_content, content_parent(rec["noon_sku"])) or {}
                fp = content_print(content) if sku else None
                if fp:
                    prints.append({**fp, "sku": sku, "partner_sku": psku})
                    extra["content_prints"] += 1
                if want_check or (not not_live and want_type):   # live: Noon's content check kept on its own
                    check_reads += 1 if want_check else 0
                    checks.append({"partner_sku": psku, "sku": sku, "summary": content_summary(content)})
                    checked.add(psku.upper())
                if want_type:
                    type_reads += 1
                    if sku.upper() not in pictured:   # no picture = written down too, asked again after 30 days
                        images.append({"sku": sku, "url": content_image(content)})
                        pictured.add(sku.upper())
                    t = content_type(content)
                    if t:
                        info.append({**t, "sku": sku, "brand": rec.get("brand") or t.get("brand")})
                        typed.add(sku.upper())
                if not_live:
                    rec["content"] = content_summary(content)
            except NoonError as exc:
                if want_check:
                    check_reads += 1
                    checked.add(psku.upper())
                if want_type:
                    type_reads += 1
                if content_unavailable(exc):  # not a product we created: Noon has no content check for it
                    extra["content_not_ours"] += 1
                    if want_type:
                        typed.add(sku.upper())
                        if sku.upper() not in pictured:
                            images.append({"sku": sku})   # no picture from Noon for it; asked again after 30 days
                            pictured.add(sku.upper())  # nothing to read; not asked again in this run
                elif not_live:
                    rec["content"] = {"problems": [f"تعذر قراءة فحص المحتوى من نون: {str(exc)[:120]}"]}
        rows.append(rec)
        if len(rows) >= SAVE_EVERY:
            flush()
        sleep(pause)

    # Partner SKUs with "/" that the Offer API can't read: Noon's Pricing API (Partner SKU in the body) says
    # active or not, and the FBN stock report says if there is stock → the same two reasons Noon gives
    if slash:
        stock = {r[0].upper(): (r[1], r[2]) for r in store.conn.execute(
            "select distinct on (upper(sku)) upper(sku), qty, day from public.noon_daily_stock"
            " where day >= %s order by upper(sku), day desc", (day - dt.timedelta(days=3),)).fetchall()}
        for i in range(0, len(slash), 100):
            part = slash[i:i + 100]
            try:
                answer = {str(x.get("partner_sku", "")).upper(): x for x in ask(client.pricing_get, [p for _, p in part])}
            except NoonError as exc:
                answer = {}
                extra["slash_pricing_error"] = f"تعذر قراءة حالة الـ Partner SKU اللي فيها / من Pricing API: {str(exc)[:150]}"
            for sku, psku in part:
                a = answer.get(psku.upper())
                if not a or (a.get("status") or {}).get("status_code", "OK") != "OK":
                    extra["slash_not_read"] = extra.get("slash_not_read", 0) + 1  # stays as it was; asked again next run
                    continue
                active = a.get("is_active")
                qty, _ = stock.get((sku or "").upper(), (None, None))
                problems = []
                if active is False:
                    problems.append("Inactive SKU")
                if qty is not None and qty <= 0:
                    problems.append("Stock Issues")
                live = bool(active) and (qty is None or qty > 0)
                rows.append({"partner_sku": psku, "sku": sku, "live": live, "is_active": active, "net_stock": qty,
                             "price": a.get("price"), "issues": [{"reason": p} for p in problems],
                             "content": {"source": "pricing_stock"}})
                extra["slash_from_pricing"] += 1
                if len(rows) >= SAVE_EVERY:
                    flush()

    # Products the Offer API never reached (Partner SKU with "/" or none): their type and picture are read from the
    # Content API by the Noon SKU directly
    for (sku,) in store.conn.execute("select sku from public.products where sku ~ '^[A-Z0-9]+-[0-9]+$'").fetchall():
        if type_reads >= TYPE_READS_PER_RUN or clock() >= stop_at:
            break
        if sku.upper() in pictured:
            continue
        type_reads += 1
        extra["read_by_noon_sku"] = extra.get("read_by_noon_sku", 0) + 1
        try:
            content = ask(client.product_content, content_parent(sku)) or {}
        except NoonError as exc:
            if content_unavailable(exc):
                extra["content_not_ours"] += 1
                typed.add(sku.upper())
                images.append({"sku": sku})
                pictured.add(sku.upper())
            continue
        images.append({"sku": sku, "url": content_image(content)})
        pictured.add(sku.upper())
        fp = content_print(content)
        if fp:
            prints.append({**fp, "sku": sku})
            extra["content_prints"] += 1
        t = content_type(content)
        if t:
            info.append({**t, "sku": sku, "brand": t.get("brand")})
            typed.add(sku.upper())
        if len(images) >= SAVE_EVERY:
            flush()
        sleep(pause)

    flush()
    total.update(extra)
    total["without_partner_sku"] = without
    total["types_read"] = type_reads
    total["content_checks_read"] = check_reads
    total["pictures_asked"] = len(pictured) - pictured_before
    return total



# ---------------------------------------------------------------------------- the price on Noon now (0067)
LIVE_PRICE_BATCH = 100


def live_price_rows(client, partner_skus: list[str], sleep: Callable[[float], None] = time.sleep,
                    batch: int = LIVE_PRICE_BATCH) -> tuple[list[dict], int]:
    """Noon's Pricing API, many Partner SKUs per request (an unknown one comes back with its own error, the rest
    still answer). Returns the rows for apply_noon_live_prices and how many Partner SKUs could not be asked."""
    rows: list[dict] = []
    failed = 0
    for i in range(0, len(partner_skus), batch):
        part = partner_skus[i:i + batch]
        for attempt in range(4):
            try:
                items = client.pricing_get(part)
                break
            except NoonError as exc:
                if ("429" in str(exc) or "Ratelimit" in str(exc)) and attempt < 3:
                    sleep(20 * (attempt + 1))
                    continue
                items = None
                break
        if items is None:
            failed += len(part)
            continue
        for it in items:
            st = it.get("status") or {}
            rows.append({"partner_sku": it.get("partner_sku"), "price": it.get("price"), "msrp": it.get("msrp"),
                         "is_active": it.get("is_active"), "status": st.get("status_code"), "message": st.get("message")})
    return rows, failed


def apply_live_prices(client, store: "NoonStore", run: int, partner_skus: list[str],
                      sleep: Callable[[float], None] = time.sleep) -> dict[str, Any]:
    rows, failed = live_price_rows(client, partner_skus, sleep)
    if not rows:
        raise ExportFailed("نون مارجّعش أسعار — السعر ماتحدّثش")
    res = store.call("select public.apply_noon_live_prices(%s, %s::jsonb)", run, store.j(rows))
    if failed:
        res["not_asked"] = failed
    return res

# ---------------------------------------------------------------------------- database
class NoonStore:
    def __init__(self, conn):
        self.conn = conn

    def call(self, sql: str, *args) -> Any:
        row = self.conn.execute(sql, args).fetchone()
        return row[0] if row else None

    def print_wanted(self) -> set[str]:
        """Partner SKUs whose content must be read this run (submitted content / images tasks, 0097)."""
        try:
            with self.conn.transaction():
                rows = self.conn.execute("select partner_sku from public.team_print_wanted()").fetchall()
        except Exception:  # an older database without 0097: nothing extra to read
            return set()
        return {str(r[0]).strip().upper() for r in rows if r[0]}

    def recently_active(self, days: int) -> set[str]:
        """SKUs sold on Noon or with FBN stock within `days` days."""
        return {r[0].upper() for r in self.conn.execute(
            "select sku from public.noon_daily_sales where day >= current_date - %s "
            "union select sku from public.noon_daily_stock where day >= current_date - %s and qty > 0",
            (days, days)).fetchall()}

    def known_skus(self) -> set[str]:
        return {r[0].upper() for r in self.conn.execute("select sku from public.products").fetchall()}

    def j(self, v) -> str:
        return json.dumps(v, ensure_ascii=False)


def sync(client: NoonClient, store: NoonStore, today: dt.date | None = None, trigger: str = "scheduled",
         sleep: Callable[[float], None] = time.sleep, clock: Callable[[], float] = time.monotonic,
         only: set[str] | None = None) -> dict[str, Any]:
    """only: run just these steps (the 12:03 and 21:03 catch-ups run sales, orders, the catalog (current customer prices), movement: Noon finishes a day's sales
    report hours after midnight, so the 02:00 run often ends a day early)."""
    today = today or dt.date.today()
    end_at = clock() + RUN_BUDGET_MIN * 60
    yesterday = today - dt.timedelta(days=1)
    week_from = (today - dt.timedelta(days=7)).isoformat()
    run = store.call("select public.start_noon_sync(%s)", trigger)
    counts: dict[str, Any] = {}
    warnings: list[str] = []

    def step(name: str, fn: Callable[[], Any]) -> None:
        try:
            counts[name] = fn()
        except (ExportFailed, NoonError) as exc:
            warnings.append(f"{name}: {exc}")
            counts[name] = {"error": str(exc)[:300]}
        except Exception as exc:  # database error in one report: undo that report only, go on with the others
            store.conn.rollback()
            warnings.append(f"{name}: {type(exc).__name__}: {str(exc)[:200]}")
            counts[name] = {"error": f"{type(exc).__name__}: {str(exc)[:200]}"}

    catalog_job: dict[str, Any] = {}
    not_live: dict[str, Any] = {}

    def catalog_not_live():
        """Noon's live catalog leaves out every product that isn't live (no stock, switched off, restricted…), so
        those vanished from the site. The not-live report has tens of thousands of products the account ever had;
        the ones kept: already on the site, FBN stock now, or sold / had FBN stock in the last year (owner, 30 Dec).
        Read before the live report (Noon allows few catalog reports in a row); used by «catalog» below."""
        code = start_export(client, "noon_catalog_catalogexport", {"country": COUNTRY, "noon_status": "not_live"}, sleep)
        header, rows = wait_export(client, code, timeout_s=NOT_LIVE_WAIT_S, sleep=sleep)
        bad: list[int] = []
        records = as_dicts(header, rows, bad)
        known = store.known_skus()
        active = store.recently_active(NOT_LIVE_DAYS)
        col, _ = choose_sku_column(records, known | active)
        if col is None:
            raise ExportFailed("مش لاقي عمود الـ SKU في تقرير المنتجات اللي مش Live")
        kept = [r for r in records if (k := r.get(col, "").strip().upper())
                and (k in known or k in active or _num(pick(r, "stock_fbn_net")) > 0)]
        not_live.update(col=col, records=kept, bad=bad[0])
        return {"rows": len(records), "kept": len(kept), "new": sum(1 for r in kept if r[col].strip().upper() not in known)}

    def catalog_start():  # Noon can take long to prepare the catalog: asked first, picked up at the end
        # right after the not-live report Noon may refuse a third catalog report for ~10 minutes: wait up to 20
        catalog_job["code"] = start_export(client, "noon_catalog_catalogexport",
                                           {"country": COUNTRY, "noon_status": "live"}, sleep,
                                           tries=20 if "catalog_not_live" in counts else 6)
        return {"export": catalog_job["code"]}

    def catalog():
        if not catalog_job.get("code"):
            raise ExportFailed(counts.get("catalog_start", {}).get("error") or "طلب تقرير الكتالوج ماتعملش")
        left = max(CATALOG_MIN_WAIT_S, (end_at - clock()) - 300)
        header, rows = wait_export(client, catalog_job["code"], timeout_s=left, sleep=sleep)
        bad: list[int] = []
        records = as_dicts(header, rows, bad)
        known = store.known_skus()
        col, share = choose_sku_column(records, known)
        if not records:
            return {"rows": 0}
        live_rows = len(records)
        # don't trust a column that doesn't match what we already have (unless the catalog here is still small)
        if col is None or (len(known) >= 100 and share < 0.3):
            raise ExportFailed(f"مش متأكد أنهي عمود في تقرير الكتالوج هو الـ SKU (أعلى تطابق {share:.0%}) — ماتحدّثش حاجة")
        offers = catalog_rows(records, col)
        complete = not bad[0]  # a row was left out → don't mark anything as "gone from Noon" today
        if bad[0]:
            warnings.append(f"catalog: {bad[0]} سطر في تقرير نون مكسور واتساب")
        # the not-live products read this run (full daily run only): added after the live ones; a SKU in both is live
        with_not_live = bool(not_live.get("records"))
        if with_not_live:
            seen = {str(o["sku"]).strip().upper() for o in offers}
            nl_col = not_live["col"]
            extra = [r for r in not_live["records"] if r.get(nl_col, "").strip().upper() not in seen]
            offers += catalog_rows(extra, nl_col)
            if not_live["bad"]:
                complete = False
        # a short report (14 Dec: 75 rows instead of ~1,850) is Noon's problem, not 1,771 products leaving Noon
        listed = store.call("select count(*) from public.noon_offers where listed "
                            "and lower(coalesce(noon_status, 'live')) = 'live'") or 0
        if listed >= 100 and live_rows < 0.5 * listed:
            complete = False
            warnings.append(f"catalog: تقرير نون فيه {live_rows} منتج Live بس من {listed} — ماحدش اتعلّم إنه اتشال من نون")
        # without this run's not-live report, the not-live products already here stay as they are (not «gone»)
        res = store.call("select public.apply_noon_offers(%s, %s, %s::jsonb, %s, %s)",
                         run, yesterday, store.j(offers), complete, with_not_live)
        res["live"], res["not_live"] = live_rows, len(offers) - live_rows
        # products: new SKUs added, name / Noon price / category updated only if different; never the barcode
        # Noon's final price (Pricing API, 0070) read in the last 36 h is newer than this report: not overwritten
        fresh = {r[0].upper() for r in store.conn.execute(
            "select sku from public.products where noon_price_checked_at > now() - interval '36 hours'").fetchall()}
        products = [{"row_no": i + 2, "sku": o["sku"], "partner_sku": o["partner_sku"], "product_name": o["title"],
                     "noon_price": None if str(o["sku"]).upper() in fresh else (o["active_price"] or o["price"]),
                     "category": o["family"]} for i, o in enumerate(offers)]
        imp = store.call("select public.import_noon_catalog('api', 'Noon API — الكتالوج اليومي', null, %s::jsonb, %s::jsonb)",
                         store.j({"sku": col, "product_name": "noon_title", "noon_price": "active_price", "category": "family_code"}),
                         store.j(products))
        res["sku_column"], res["sku_match"] = col, round(share, 3)
        if not complete and listed >= 100 and live_rows < 0.5 * listed:
            res["short_report"] = {"rows": live_rows, "listed": listed}
        res["products"] = {k: imp.get(k) for k in ("new", "updated", "unchanged", "errors")}
        return res

    def sales():
        header, rows = run_export(client, "noon_catalog_reports_productviewsandsalesdata",
                                  {"lang": "en", "country": COUNTRY, "from_date": week_from, "to_date": yesterday.isoformat()},
                                  sleep=sleep)
        return store.call("select public.apply_noon_sales(%s, %s::jsonb, true)", run, store.j(sales_rows(as_dicts(header, rows))))

    def stock():
        header, rows = run_export(client, "fbn_inventory_fbninventorydetailreport",
                                  {"country": COUNTRY, "close_date": yesterday.isoformat()}, sleep=sleep)
        records = as_dicts(header, rows)
        data = stock_rows(records)
        if not data:  # an empty report would make every product look "out of stock" → keep yesterday's numbers
            raise ExportFailed("تقرير المخزون رجع فاضي — المخزون ماتحدّثش النهارده")
        res = store.call("select public.apply_noon_stock(%s, %s, %s::jsonb, true)", run, yesterday, store.j(data))
        res["types"] = store.call("select public.apply_noon_stock_types(%s, %s::jsonb)", yesterday,
                                  store.j([{"sku": e["sku"], "types": e["types"]} for e in data]))
        res["inventory_types"] = inventory_type_totals(data)
        sizes = size_info_rows(records)
        res["sizes"] = store.call("select public.apply_noon_product_info(%s::jsonb)", store.j(sizes)) if sizes else 0
        return res

    def orders():
        # the night's run reads 30 days: a late delivery / failed delivery changes an older order («مطابقة نون»)
        frm = week_from if only is not None else (today - dt.timedelta(days=30)).isoformat()
        header, rows = run_export(client, "noon_noonoms_ordersexport",
                                  {"from_date": frm, "to_date": yesterday.isoformat()}, sleep=sleep)
        return store.call("select public.apply_noon_orders(%s, %s::jsonb)", run, store.j(order_rows(as_dicts(header, rows))))

    def fees():
        needs = store.call("select public.noon_recon_needs(%s)", yesterday)
        header, rows = run_export(client, "noon_financeweb_transactionviewreportonitemlevel",
                                  {"from_date": min(week_from, needs["statements_from"]), "to_date": yesterday.isoformat()}, sleep=sleep)
        records = as_dicts(header, rows)
        res = store.call("select public.apply_noon_fees(%s, %s::jsonb)", run, store.j(fee_rows(records)))
        res["statements"] = store.call("select public.apply_noon_statement_lines(%s, %s::jsonb)", run,
                                       store.j(statement_rows(records)))["rows"]
        return res

    def recon():  # «مطابقة نون» (0143): every stock movement by day, the sold pieces that left, Noon's stock at the day's end
        needs = store.call("select public.noon_recon_needs(%s)", yesterday)
        res: dict[str, Any] = {}
        since = needs["moves_from"]
        header, rows = run_export(client, "fbn_inventoryv2_ledgersummaryview",
                                  {"country_code": COUNTRY.upper(), "aggregate_by_time": "daily"}, sleep=sleep, since=("date", since))
        res["moves"] = store.call("select public.apply_noon_stock_moves(%s, %s, %s::jsonb)", run, since,
                                  store.j(stock_move_rows(as_dicts(header, rows), today.isoformat())))["rows"]
        header, rows = run_export(client, "fbn_inventoryv2_ledgerdetailedview",
                                  {"country_code": COUNTRY.upper(), "transaction_type": "customer_outbound"}, sleep=sleep,
                                  since=("transaction_date", needs["items_from"]))
        res["items"] = store.call("select public.apply_noon_outbound_items(%s, %s::jsonb)", run,
                                  store.j(outbound_rows(as_dicts(header, rows), today.isoformat())))["rows"]
        # Noon's stock report labelled X is the stock after X+1's movements
        for day in needs["stock_days"]:
            label = dt.date.fromisoformat(day) - dt.timedelta(days=1)
            header, rows = run_export(client, "fbn_inventory_fbninventorydetailreport",
                                      {"country": COUNTRY, "close_date": label.isoformat()}, sleep=sleep)
            res[f"stock {day}"] = store.call("select public.apply_noon_recon_stock(%s, %s, %s::jsonb)", run, day,
                                             store.j(recon_stock_rows(as_dicts(header, rows))))["rows"]
        return res

    def ledger():  # stored pieces (inbound, by ASN) and customer returns for «متابعة الحساب» — the whole history, replaced
        res = {}
        for kind in LEDGER_KINDS:
            header, rows = run_export(client, "fbn_inventoryv2_ledgerdetailedview",
                                      {"country_code": COUNTRY.upper(), "transaction_type": kind}, sleep=sleep)
            res[kind] = store.call("select public.apply_noon_ledger(%s, %s, %s::jsonb)", run, kind,
                                   store.j(ledger_rows(as_dicts(header, rows))))
        return res

    def listing():  # early: every product, every day (after the stock report, which it uses for "/" Partner SKUs)
        left = (end_at - clock()) / 60 - 30  # the reports and the catalog report still need their time after it
        return check_listings(client, store, run, today, sleep=sleep, clock=clock,
                              max_minutes=max(5.0, min(LISTING_MAX_MINUTES, left)))

    def listing_new():  # products the catalog just added: checked today too
        left = (end_at - clock()) / 60 - 2
        new = check_listings(client, store, run, today, sleep=sleep, clock=clock, max_minutes=max(3.0, left),
                             only_new=True)
        first = counts.get("listing")
        if isinstance(first, dict) and "error" not in first:
            for k, v in new.items():
                if isinstance(v, int) and not isinstance(v, bool) and k != "without_partner_sku":
                    first[k] = first.get(k, 0) + v
            return None
        return new

    def live_prices():  # Noon's FINAL price now (السعر النهائي, Pricing API) → the product's «سعر Noon» (0070)
        pskus = [r[0] for r in store.conn.execute(
            "select distinct btrim(partner_sku) from public.products where coalesce(btrim(partner_sku), '') <> '' order by 1").fetchall()]
        return apply_live_prices(client, store, run, pskus, sleep)

    def pricing():  # every product's 15 % price again (Noon prices, sizes, the home contract dates)
        return {"products": store.call("select public.refresh_pricing()")}

    def movement():  # growth + stagnation of every product (owner rules, project doc 06)
        return {"products": store.call("select public.refresh_movement()")}

    for name, fn in (("catalog_not_live", catalog_not_live), ("catalog_start", catalog_start), ("stock", stock), ("listing", listing), ("sales", sales),
                     ("orders", orders), ("fees", fees), ("ledger", ledger), ("recon", recon), ("catalog", catalog), ("live_prices", live_prices), ("listing_new", listing_new),
                     ("pricing", pricing), ("movement", movement)):
        if only is not None and name not in only:
            continue
        step(name, fn)
        if counts.get(name, 0) is None:
            counts.pop(name)
        store.conn.commit()
    if only is not None:
        counts["only"] = sorted(only)
    if "error" not in counts.get("catalog_start", {}):
        counts.pop("catalog_start", None)  # only kept when asking Noon for the catalog failed

    ok = sum(1 for k, v in counts.items()
             if k not in ("pricing", "movement", "catalog_start", "listing_new", "only") and "error" not in v)
    status = "completed" if ok else "failed"
    store.call("select public.finish_noon_sync(%s, %s::public.run_status, %s::jsonb, %s::jsonb, %s)",
               run, status, store.j(counts), store.j(warnings), None if ok else "كل التقارير فشلت")
    store.conn.commit()
    return {"run_id": run, "status": status, "counts": counts, "warnings": warnings}


def render_summary(result: dict[str, Any]) -> str:
    names = {"catalog_not_live": "المنتجات اللي مش Live على نون", "catalog": "الكتالوج", "listing": "حالة كل منتج على نون وأسباب المشكلة", "sales": "المبيعات والزوار والـ Buy Box", "stock": "مخزون FBN",
             "orders": "الطلبات", "fees": "الرسوم وصافي كل قطعة", "recon": "مطابقة نون (حركات المخزون والرصيد)", "live_prices": "السعر النهائي لكل منتج على نون", "pricing": "التسعير (سعر الهدف لكل منتج)",
             "movement": "النمو والركود لكل منتج"}
    out = [f"# مزامنة Noon اليومية — #{result['run_id']} ({'✅' if result['status'] == 'completed' else '❌'})", ""]
    for k, label in names.items():
        v = result["counts"].get(k, {})
        if "error" in v:
            out.append(f"- ❌ {label}: {v['error'][:200]}")
        else:
            out.append(f"- ✅ {label}: {json.dumps(v, ensure_ascii=False)}")
    return "\n".join(out) + "\n"


def main() -> int:
    from . import config
    from .db import DatabaseError, _connect

    try:
        creds = NoonCredentials.from_json(config._require("NOON_CREDENTIALS_JSON"))
        dsn = config.database_url()
        client = NoonClient(creds).login()
        with _connect(dsn) as conn:
            only = {x.strip() for x in os.environ.get("NOON_SYNC_ONLY", "").split(",") if x.strip()} or None
            result = sync(client, NoonStore(conn), trigger=os.environ.get("NOON_SYNC_TRIGGER", "scheduled"), only=only)
            # the heavy pages read a copy computed after each sync (0083); a failure here doesn't fail the sync
            try:
                conn.commit()
                conn.execute("select public.refresh_overview_cache()")
                conn.commit()
            except Exception as exc:  # noqa: BLE001 — pages then compute live, as before
                conn.rollback()
                print(f"⚠️ pages copy: {type(exc).__name__}", file=sys.stderr)
    except (NoonError, config.ConfigError, DatabaseError) as exc:
        print(f"❌ {exc}", file=sys.stderr)
        return 1
    except Exception as exc:  # e.g. another sync already running — short message, no connection details
        print(f"❌ {type(exc).__name__}: {str(exc).splitlines()[0][:300] if str(exc) else ''}", file=sys.stderr)
        return 1
    summary = render_summary(result)
    from .db import current_account
    if current_account() != "shop":
        summary = f"## حساب نون: {current_account()}\n\n" + summary
    step_summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if step_summary:
        with open(step_summary, "a", encoding="utf-8") as fh:
            fh.write(summary)
    print(summary)
    return 0 if result["status"] == "completed" else 1


if __name__ == "__main__":
    sys.exit(main())
