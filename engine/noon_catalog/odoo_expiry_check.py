"""Read-only check: does Odoo keep expiry dates on lots (stock.lot / stock.production.lot)?

Prints only counts: whether the expiry fields exist, how many lots have a date, and how many quants in the
showroom carry a lot with a date. Run: GitHub Actions → Odoo expiry check → Run workflow.
"""
from __future__ import annotations

import sys

from .odoo_client import OdooClient, OdooError
from .odoo_noon_transfers import SHOWROOM, NOON_SHOP, location_id


def main() -> int:
    from . import config
    try:
        client = OdooClient(config.odoo_config()).connect()
    except (OdooError, config.ConfigError) as exc:
        print(f"❌ {exc}", file=sys.stderr)
        return 1
    model = None
    for m in ("stock.lot", "stock.production.lot"):
        try:
            fields = client.fields_get(m)
            model = m
            break
        except OdooError:
            continue
    if not model:
        print("no lot model"); return 0
    date_fields = [f for f in ("expiration_date", "use_date", "removal_date", "alert_date", "life_date") if f in fields]
    print(f"lot model: {model}; expiry fields: {date_fields or 'none'}")
    try:
        prod = client.fields_get("product.template")
        print("product.template use_expiration_date:", "use_expiration_date" in prod, "| tracking:", "tracking" in prod)
        if "tracking" in prod:
            for v in ("lot", "serial", "none"):
                print(f"  templates tracking={v}:", client.call("product.template", "search_count", domain=[["tracking", "=", v]]))
        if "use_expiration_date" in prod:
            print("  templates with expiry on:", client.call("product.template", "search_count", domain=[["use_expiration_date", "=", True]]))
    except OdooError as e:
        print("product fields:", type(e).__name__)
    total = client.call(model, "search_count", domain=[])
    print("lots:", total)
    for f in date_fields:
        print(f"  lots with {f}:", client.call(model, "search_count", domain=[[f, "!=", False]]))
    for name, loc in (("showroom", SHOWROOM), ("noon store", NOON_SHOP)):
        try:
            lid = location_id(client, loc)
            q = client.call("stock.quant", "search_count", domain=[["location_id", "child_of", lid], ["quantity", ">", 0]])
            ql = client.call("stock.quant", "search_count", domain=[["location_id", "child_of", lid], ["quantity", ">", 0], ["lot_id", "!=", False]])
            print(f"{name}: quants {q}, with a lot {ql}")
            if date_fields:
                qd = client.call("stock.quant", "search_count", domain=[["location_id", "child_of", lid], ["quantity", ">", 0],
                                                                       [f"lot_id.{date_fields[0]}", "!=", False]])
                print(f"{name}: quants whose lot has {date_fields[0]}: {qd}")
        except OdooError as e:
            print(name, "error:", type(e).__name__)
    return 0


if __name__ == "__main__":
    sys.exit(main())
