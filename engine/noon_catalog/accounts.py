"""Run an engine step for every Noon account other than شوب (migration 0130).

    python -m noon_catalog.accounts list
    python -m noon_catalog.accounts run noon_catalog.cost_refresh --trigger scheduled
    python -m noon_catalog.accounts sql "select public.refresh_overview_cache()"
    python -m noon_catalog.accounts ready storeco      (in a workflow: NOON_CREDENTIALS_JSON set = the key)
    python -m noon_catalog.accounts close-stopped storeco   (a stopped sync / old-data run closes its record)

`run` starts the module once per account with NOON_ACCOUNT set (the connection then works on that account's copy);
`sql` runs one statement on each account's copy. `ready` says (ok=true/false in GITHUB_OUTPUT) whether a Noon run
for that account can go: شوب always; another account when its key is set — an account still switched off is
switched on then (its copy is built), so adding ميجا's key in GitHub is all it takes. Odoo itself is read by each run; what it writes that is shared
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


def ready(code: str) -> bool:
    code = (code or "shop").strip().lower()
    if code == "shop":
        return True
    if not (os.environ.get("NOON_CREDENTIALS_JSON") or "").strip():
        print(f"حساب {code}: مفتاح نون بتاعه لسه مش متحط في GitHub — اتخطّى")
        return False
    with _connect(config.database_url(), "shop") as conn:
        conn.autocommit = True
        row = conn.execute("select active from public.accounts where code = %s", (code,)).fetchone()
        if not row:
            print(f"::warning::حساب {code} مش متسجل في الموقع")
            return False
        if not row[0]:
            conn.execute("update public.accounts set active = true where code = %s", (code,))
            print(conn.execute("select app_private.accounts_sync()").fetchone()[0])
            print(f"حساب {code} اتفعّل واتعملتله نسخته")
    return True


def close_stopped(code: str) -> int:
    """A Noon sync or old-data run that was stopped (cancelled, timed out) leaves its record «running», and the next
    run of the account waits up to 3 hours for it. Called by the workflow when the job is stopped: the account's
    runs can't overlap (one at a time per account), so a «running» one is this one."""
    with _connect(config.database_url(), (code or "shop").strip().lower()) as conn:
        n = conn.execute("""update public.noon_sync_runs set status = 'failed', finished_at = now(),
                                   error = coalesce(error, 'اتوقفت قبل ما تخلص')
                             where status = 'running' and trigger in ('scheduled', 'manual', 'backfill')""").rowcount
        conn.commit()
    print(f"حساب {code}: اتقفل {n} تشغيلة كانت متعلّمة «شغالة»")
    return n


def main(argv: list[str]) -> int:
    if argv and argv[0] == "close-stopped":
        close_stopped(argv[1] if len(argv) > 1 else "shop")
        return 0
    if argv and argv[0] == "ready":
        ok = ready(argv[1] if len(argv) > 1 else "shop")
        out = os.environ.get("GITHUB_OUTPUT")
        if out:
            with open(out, "a", encoding="utf-8") as fh:
                fh.write(f"ok={'true' if ok else 'false'}\n")
        return 0
    if not argv or argv[0] not in ("list", "run", "sql"):
        print(__doc__)
        return 2
    try:
        codes = other_accounts(config.database_url())
    except DatabaseError as exc:
        print(f"::error::{exc}")
        return 1
    only = (os.environ.get("NOON_ONLY_ACCOUNT") or "").strip().lower()
    if only:   # a run asked for one account (the site's «مزامنة Odoo» on that account)
        codes = [c for c in codes if c == only]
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
