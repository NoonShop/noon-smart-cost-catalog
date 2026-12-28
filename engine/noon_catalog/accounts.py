"""Run an engine step for every Noon account other than شوب (migration 0130).

    python -m noon_catalog.accounts list
    python -m noon_catalog.accounts run noon_catalog.cost_refresh --trigger scheduled
    python -m noon_catalog.accounts sql "select public.refresh_overview_cache()"

`run` starts the module once per account with NOON_ACCOUNT set (the connection then works on that account's copy);
`sql` runs one statement on each account's copy. Odoo itself is read by each run; what it writes that is shared
(odoo_* tables) is written by the شوب run only. A failing account is reported and the others still run.
"""
from __future__ import annotations

import os
import subprocess
import sys

from . import config
from .db import DatabaseError, _connect


def other_accounts(dsn: str) -> list[str]:
    with _connect(dsn, "shop") as conn:
        rows = conn.execute(
            """select a.code from public.accounts a
                where a.active and a.schema_name <> 'public'
                  and exists (select 1 from pg_namespace n where n.nspname = a.schema_name)
                order by a.sort, a.code""").fetchall()
    return [r[0] for r in rows]


def main(argv: list[str]) -> int:
    if not argv or argv[0] not in ("list", "run", "sql"):
        print(__doc__)
        return 2
    try:
        codes = other_accounts(config.database_url())
    except DatabaseError as exc:
        print(f"::error::{exc}")
        return 1
    if argv[0] == "list":
        print(" ".join(codes))
        return 0
    failed = []
    for code in codes:
        print(f"::group::حساب {code}")
        if argv[0] == "run":
            rc = subprocess.call([sys.executable, "-m", *argv[1:]], env={**os.environ, "NOON_ACCOUNT": code})
        else:
            try:
                with _connect(config.database_url(), code) as conn:
                    conn.execute(argv[1])
                    conn.commit()
                rc = 0
            except Exception as exc:  # noqa: BLE001 — one account's failure doesn't stop the others
                print(f"::error::{code}: {type(exc).__name__}: {str(exc)[:300]}")
                rc = 1
        print("::endgroup::")
        if rc:
            failed.append(code)
    if failed:
        print(f"::error::ماخلصش على: {', '.join(failed)}")
        return 1
    print(f"خلص على: {', '.join(codes) or 'مفيش حسابات تانية'}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
