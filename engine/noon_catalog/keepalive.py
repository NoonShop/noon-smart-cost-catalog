"""Tiny daily query so the free Supabase project is not paused for inactivity."""
from __future__ import annotations

import sys

from . import config, db


def main() -> int:
    try:
        with db.Store(config.database_url()) as store:
            n = store._one("select count(*) from public.products")
    except (config.ConfigError, db.DatabaseError) as exc:
        print(f"❌ {exc}", file=sys.stderr)
        return 1
    print(f"✅ قاعدة البيانات شغالة — {n} منتج في الكتالوج")
    return 0


if __name__ == "__main__":
    sys.exit(main())
