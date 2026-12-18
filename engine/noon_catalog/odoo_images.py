"""Product pictures from Odoo (read-only) for products Noon has no picture for.

Noon's Content API gives no picture for a listing another seller created (we only sell on it). Odoo keeps a small
picture on most products: the 128 px one is read for every catalog product linked to Odoo that has neither a Noon
picture nor an Odoo picture yet, and kept in product_thumbs. "No picture in Odoo" is written down too and asked again
after 30 days. Prints counts only.
"""
from __future__ import annotations

import base64
import os
import sys
from typing import Any

from .odoo_client import OdooClient, OdooError

CHUNK = 100
MAX_BYTES = 250_000   # a 128 px picture is a few KB; anything bigger is skipped


def picture_field(client: OdooClient) -> str | None:
    fields = client.fields_get("product.product")
    for f in ("image_128", "image_small"):          # Odoo 13+ / Odoo 12 and older
        if f in fields:
            return f
    return None


def mime_of(raw: bytes) -> str | None:
    if raw.startswith(b"\x89PNG"):
        return "image/png"
    if raw.startswith(b"\xff\xd8"):
        return "image/jpeg"
    if raw.startswith(b"GIF8"):
        return "image/gif"
    if raw[:4] == b"RIFF" and raw[8:12] == b"WEBP":
        return "image/webp"
    return None   # SVG placeholders and anything else are not shown


def wanted(store) -> list[tuple[str, int]]:
    """(sku, odoo product id) of products with no Noon picture and no Odoo picture yet."""
    return [(r[0], r[1]) for r in store.conn.execute("""
        select p.sku, p.odoo_product_id from public.products p
         where p.odoo_product_id is not null
           and not exists (select 1 from public.noon_product_images i where upper(i.sku) = upper(p.sku) and i.url is not null)
           and not exists (select 1 from public.product_thumbs t where upper(t.sku) = upper(p.sku)
                            and (t.data is not null or t.updated_at > now() - interval '30 days'))""").fetchall()]


def sync_pictures(client: OdooClient, store) -> dict[str, Any]:
    field = picture_field(client)
    if not field:
        return {"wanted": 0, "saved": 0, "none": 0, "note": "Odoo has no picture field on product.product"}
    want = wanted(store)
    by_id: dict[int, list[str]] = {}
    for sku, pid in want:
        by_id.setdefault(int(pid), []).append(sku)
    ids = sorted(by_id)
    saved = none = 0
    for i in range(0, len(ids), CHUNK):
        part = ids[i:i + CHUNK]
        got = {r["id"]: r.get(field) for r in client.search_read(
            "product.product", [["id", "in", part], ["active", "in", [True, False]]], [field])}
        rows = []
        for pid in part:
            b64 = got.get(pid) or ""
            mime = None
            if isinstance(b64, str) and b64 and len(b64) * 3 // 4 <= MAX_BYTES:
                try:
                    mime = mime_of(base64.b64decode(b64[:64] + "=" * (-len(b64[:64]) % 4)))
                except ValueError:
                    mime = None
            for sku in by_id[pid]:
                if mime:
                    rows.append({"sku": sku, "mime": mime, "data": b64})
                    saved += 1
                else:
                    rows.append({"sku": sku})
                    none += 1
        store.call("select public.apply_product_thumbs(%s::jsonb)", store.j(rows))
    return {"wanted": len(want), "saved": saved, "none": none}


def main() -> int:
    from . import config
    from .db import DatabaseError, _connect
    from .noon_sync import NoonStore

    try:
        client = OdooClient(config.odoo_config()).connect()
        with _connect(config.database_url()) as conn:
            c = sync_pictures(client, NoonStore(conn))
    except (OdooError, config.ConfigError, DatabaseError) as exc:
        print(f"❌ {exc}", file=sys.stderr)
        return 1
    except Exception as exc:  # short message, no connection details
        print(f"❌ {type(exc).__name__}: {str(exc).splitlines()[0][:300] if str(exc) else ''}", file=sys.stderr)
        return 1
    text = (f"### صور المنتجات من Odoo\n- محتاجين صورة: {c['wanted']}\n- اتحفظت صورة: {c['saved']}\n"
            f"- Odoo مافيهوش صورة: {c['none']}\n" + (f"- {c['note']}\n" if c.get("note") else ""))
    print(text)
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as fh:
            fh.write(text)
    return 0


if __name__ == "__main__":
    sys.exit(main())
