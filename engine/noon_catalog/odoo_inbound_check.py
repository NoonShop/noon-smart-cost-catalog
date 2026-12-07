"""Read-only check: products with Noon stock but no inbound transfer in the site ("مايتحكمش عليه").

For their barcodes, looks in Odoo at every done move INTO the Noon Shop Store (the location and anything under it)
and counts them by the location they came from — to find routes the transfers reader does not see yet
(sub-locations, transit locations, receipts straight from a vendor...). Prints counts and location names only.

Run: python -m noon_catalog.odoo_inbound_check   (GitHub Actions → Odoo inbound check → Run workflow)
"""
from __future__ import annotations

import os
import sys
from collections import Counter, defaultdict

from .odoo_client import OdooClient, OdooError
from .odoo_noon_transfers import NOON_SHOP, SHOWROOM, _m2o, location_id

PAGE = 2000


def rows_of(store, sql: str) -> list[tuple]:
    with store.conn.cursor() as cur:
        cur.execute(sql)
        return cur.fetchall()


def check(client: OdooClient, store) -> dict:
    rows = rows_of(store, 
        "select btrim(p.barcode) from public.product_movement m join public.products p on p.id = m.product_id "
        "where m.stag_status = 'no_transfer' and nullif(btrim(p.barcode), '') is not null")
    bcs = sorted({r[0] for r in rows})
    in_site = {r[0] for r in rows_of(store, 
        "select distinct btrim(barcode) from public.odoo_noon_transfers where direction = 'in' and barcode is not null")}
    zero_share = [b for b in bcs if b in in_site]   # the barcode has transfers, this SKU got no share of them

    found: dict[int, str] = {}
    for i in range(0, len(bcs), 300):
        for r in client.search_read("product.product", [["barcode", "in", bcs[i:i + 300]], ["active", "in", [True, False]]],
                                    ["barcode"], limit=1000):
            found[int(r["id"])] = r["barcode"]
    missing_in_odoo = len(set(bcs) - set(found.values()))

    noon = location_id(client, NOON_SHOP)
    showroom = location_id(client, SHOWROOM)
    by_src: Counter = Counter()
    by_dst: Counter = Counter()
    products_by_src: dict[str, set] = defaultdict(set)
    pids = sorted(found)
    for i in range(0, len(pids), 300):
        domain = [["product_id", "in", pids[i:i + 300]], ["state", "=", "done"],
                  ["location_dest_id", "child_of", noon], "!", ["location_id", "child_of", noon]]
        offset = 0
        while True:
            page = client.call("stock.move", "search_read", domain=domain,
                               fields=["location_id", "location_dest_id", "product_id"], limit=PAGE, offset=offset)
            for m in page:
                src = _m2o(m.get("location_id"))[1] or "?"
                by_src[src] += 1
                by_dst[_m2o(m.get("location_dest_id"))[1] or "?"] += 1
                products_by_src[src].add(_m2o(m.get("product_id"))[0])
            if len(page) < PAGE:
                break
            offset += PAGE
    showroom_name = client.search_read("stock.location", [["id", "=", showroom]], ["complete_name"], limit=1)[0]["complete_name"]
    per_bc = Counter(r[0] for r in rows)
    in_odoo = set(found.values())
    top = [(b, n, b in in_odoo) for b, n in per_bc.most_common(12)]
    by_month = rows_of(store,
        "select to_char(date_trunc('month', done_at at time zone 'Asia/Riyadh'), 'YYYY-MM'), count(*), "
        "sum(case when qty <= 2 then 1 else 0 end), count(distinct barcode) from public.odoo_noon_transfers "
        "where source = 'adjustment' group by 1 order by 1")
    last_from_adj = rows_of(store,
        "select m.stag_status, count(*) from public.product_movement m join public.products p on p.id = m.product_id "
        "where m.last_in_day is not null and exists (select 1 from public.odoo_noon_transfers o where o.source = 'adjustment' "
        "and btrim(o.barcode) = btrim(p.barcode) and (o.done_at at time zone 'Asia/Riyadh')::date = m.last_in_day) "
        "and not exists (select 1 from public.odoo_noon_transfers o where o.source = 'showroom' and o.direction = 'in' "
        "and btrim(o.barcode) = btrim(p.barcode) and (o.done_at at time zone 'Asia/Riyadh')::date = m.last_in_day) "
        "group by 1 order by 2 desc")
    stag_all = rows_of(store, "select stag_status, count(*) from public.product_movement group by 1 order by 2 desc")
    recent = rows_of(store,
        "select count(*), count(distinct btrim(barcode)), coalesce(sum(qty), 0)::int from public.odoo_noon_transfers "
        "where direction = 'in' and source = 'showroom' and done_at >= now() - interval '30 days'")[0]
    recent_never = rows_of(store,
        "select count(*) filter (where m.last_sale_day is null), count(*) from public.product_movement m "
        "where m.stag_status = 'recent'")[0]
    return {"recent": recent, "recent_never": recent_never, "by_month": by_month, "last_from_adj": last_from_adj, "stag_all": stag_all, "top": top, "skus": len(rows), "barcodes": len(bcs), "zero_share": len(zero_share), "missing_in_odoo": missing_in_odoo,
            "by_src": by_src.most_common(15), "by_dst": by_dst.most_common(10),
            "products_by_src": {k: len(v) for k, v in products_by_src.items()}, "showroom": showroom_name}


def render(r: dict) -> str:
    out = ["# فحص «مايتحكمش عليه» في Odoo (قراءة بس)", "",
           f"- منتجات عليها مخزون ومالهاش تحويل: **{r['skus']}** ({r['barcodes']} باركود)",
           f"- منها باركود ليه تحويلات بس الـ SKU ده ماخدش نصيب (ماباعش وإخواته باعوا): **{r['zero_share']}**",
           f"- باركود مش موجود على أي منتج في Odoo: **{r['missing_in_odoo']}**", "",
           "## البضاعة دي دخلت مستودع نون منين (حركات منتهية)", "",
           "| المكان اللي جاية منه | عدد الحركات | عدد المنتجات |", "|---|---|---|"]
    for src, n in r["by_src"]:
        out.append(f"| {src} | {n} | {r['products_by_src'].get(src, 0)} |")
    if not r["by_src"]:
        out.append("| — مفيش أي حركة دخول لمستودع نون للمنتجات دي | 0 | 0 |")
    out += ["", "## أكتر باركود متكرر بين المنتجات دي", "", "| الباركود | عدد الـ SKUs | موجود في Odoo؟ |", "|---|---|---|"]
    for b, n, ok in r["top"]:
        out.append(f"| `{b}` | {n} | {'✅' if ok else '❌'} |")
    out += ["", "## تسويات الجرد اللي دخّلت بضاعة مستودع نون، بالشهر", "",
            "| الشهر | عدد السطور | منها 1 أو 2 قطعة | عدد الباركود |", "|---|---|---|---|"]
    for mth, n, small, nb in r["by_month"]:
        out.append(f"| {mth} | {n} | {small} | {nb} |")
    out += ["", "## منتجات آخر دخول ليها بقى تسوية جرد (مش تحويل)", "", "| حالة الركود | عدد |", "|---|---|"]
    for st, n in r["last_from_adj"]:
        out.append(f"| {st} | {n} |")
    rc, rb, rq = r["recent"]
    nv, nr = r["recent_never"]
    out += ["", "## «وارد حديثًا»", "",
            f"- تحويلات من صالة العرض لنون في آخر 30 يوم: {rc} سطر، {rb} باركود، {rq} قطعة",
            f"- منتجات «وارد حديثًا»: {nr}، منها {nv} عمرها ما باعت خالص في تقرير المبيعات (منتج جديد على نون)"]
    out += ["", "## الركود دلوقتي لكل المنتجات", "", "| الحالة | عدد |", "|---|---|"]
    for st, n in r["stag_all"]:
        out.append(f"| {st} | {n} |")
    out += ["", "## داخلة على أنهي مكان جوه مستودع نون", "", "| المكان | عدد الحركات |", "|---|---|"]
    for dst, n in r["by_dst"]:
        out.append(f"| {dst} | {n} |")
    return "\n".join(out) + "\n"


def main() -> int:
    from . import config
    from .db import DatabaseError, _connect
    from .noon_sync import NoonStore

    try:
        client = OdooClient(config.odoo_config()).connect()
        with _connect(config.database_url()) as conn:
            res = check(client, NoonStore(conn))
    except (OdooError, config.ConfigError, DatabaseError) as exc:
        print(f"❌ {exc}", file=sys.stderr)
        return 1
    except Exception as exc:  # short message, no connection details
        print(f"❌ {type(exc).__name__}: {str(exc).splitlines()[0][:300] if str(exc) else ''}", file=sys.stderr)
        return 1
    text = render(res)
    print(text)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as fh:
            fh.write(text)
    return 0


if __name__ == "__main__":
    sys.exit(main())
