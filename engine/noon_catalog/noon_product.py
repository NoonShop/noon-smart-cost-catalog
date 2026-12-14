"""Update ONE product from Noon now (owner request 2026-12-07) — the "تحديث من نون" button on its page.

Asks Noon about this product only (read-only): live or not and Noon's reasons, active flag, net stock, price
(Offer API; Pricing API for Partner SKUs with "/"), the content check when it is not live, its product type
if still unknown. Then its pricing and the movement are computed again. Noon's reports (sales, Buy Box,
FBN stock report, orders, fees) are only in the daily sync — they come as whole reports, not per product.

Run: NOON_SKU=<sku> python -m noon_catalog.noon_product   (GitHub Actions → Noon product → Run workflow)
"""
from __future__ import annotations

import datetime as dt
import os
import sys
from typing import Any

from .noon_client import NoonClient, NoonCredentials, NoonError
from .noon_sync import ExportFailed, NoonStore, apply_live_prices, check_listings


class ProductError(RuntimeError):
    pass


def sync_product(client, store: NoonStore, sku: str, today: dt.date | None = None) -> dict[str, Any]:
    today = today or dt.date.today()
    row = store.conn.execute("select id, sku, nullif(btrim(partner_sku), '') from public.products where upper(sku) = upper(%s)",
                             (sku.strip(),)).fetchone()
    if not row:
        raise ProductError(f"المنتج {sku} مش موجود في الموقع")
    pid, sku, psku = row
    run = store.call("select public.start_noon_product_sync(%s)", sku)
    store.conn.commit()
    counts: dict[str, Any] = {}
    warnings: list[str] = []
    error = None
    try:
        if not psku:
            raise ExportFailed("المنتج مالوش Partner SKU — نون مابيعرفوش غير بيه")
        res = check_listings(client, store, run, today, max_minutes=5, only_sku=sku)
        counts["listing"] = {k: v for k, v in res.items() if k != "without_partner_sku"}
        if not res.get("rows"):
            warnings.append("نون مارجّعش حالة للمنتج ده — جرّب تاني بعد شوية")
        try:  # Noon's base price now (0067/0068, kept apart) — a failure here doesn't fail the button
            counts["price"] = apply_live_prices(client, store, run, [psku])
        except (ExportFailed, NoonError) as exc:
            warnings.append(f"السعر: {exc}")
        store.call("select app_private.refresh_product_price(%s)", pid)
        counts["movement"] = {"products": store.call("select public.refresh_movement()")}
        status = "completed" if res.get("rows") else "failed"
        if status == "failed":
            error = warnings[-1]
    except (ExportFailed, NoonError) as exc:
        store.conn.rollback()
        status, error = "failed", str(exc)[:300]
    store.call("select public.finish_noon_sync(%s, %s::public.run_status, %s::jsonb, %s::jsonb, %s)",
               run, status, store.j(counts), store.j(warnings), error)
    store.conn.commit()
    listing = store.conn.execute(
        "select live, net_stock, price, app_private.noon_issue_text(issues, content), error from public.noon_listing_status"
        " where upper(sku) = upper(%s) order by checked_at desc nulls last limit 1", (sku,)).fetchone()
    return {"run_id": run, "sku": sku, "status": status, "error": error, "warnings": warnings, "listing": listing}


def render_summary(r: dict[str, Any]) -> str:
    out = [f"# تحديث المنتج {r['sku']} من نون — {'✅' if r['status'] == 'completed' else '❌'}", ""]
    if r.get("error"):
        out.append(f"- ❌ {r['error']}")
    li = r.get("listing")
    if li and r["status"] == "completed":
        live, stock, price, issues, err = li
        out.append(f"- {'✅ Live' if live else '⛔ مش Live'} — المخزون {stock if stock is not None else '—'} — السعر {price if price is not None else '—'}")
        if issues:
            out.append(f"- أسباب نون: {issues}")
        if err:
            out.append(f"- {err}")
    return "\n".join(out) + "\n"


def main() -> int:
    from . import config
    from .db import DatabaseError, _connect

    sku = (os.environ.get("NOON_SKU") or "").strip()
    if not sku:
        print("❌ NOON_SKU مش مكتوب", file=sys.stderr)
        return 1
    try:
        creds = NoonCredentials.from_json(config._require("NOON_CREDENTIALS_JSON"))
        client = NoonClient(creds).login()
        with _connect(config.database_url()) as conn:
            result = sync_product(client, NoonStore(conn), sku)
    except (NoonError, ProductError, config.ConfigError, DatabaseError) as exc:
        print(f"❌ {exc}", file=sys.stderr)
        return 1
    except Exception as exc:  # short message, no connection details
        print(f"❌ {type(exc).__name__}: {str(exc).splitlines()[0][:300] if str(exc) else ''}", file=sys.stderr)
        return 1
    summary = render_summary(result)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as fh:
            fh.write(summary)
    print(summary)
    return 0 if result["status"] == "completed" else 1


if __name__ == "__main__":
    sys.exit(main())
