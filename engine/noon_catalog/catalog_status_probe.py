"""Which noon_status values Noon's catalog report accepts, and how many products each brings.

Read-only: asks Noon for the catalog report once per value and prints COUNTS only (the repo and its logs are
public: no SKUs, names or prices). Run by hand: Actions → Noon catalog status probe.
"""
from __future__ import annotations

import collections
import os
import re
import sys
import time

from .noon_client import NoonClient, NoonCredentials, NoonError
from .noon_sync import COUNTRY, ExportFailed, as_dicts, pick, run_export

VALUES = [v.strip() for v in os.environ.get(
    "PROBE_VALUES", "live,all,inactive,not_live,active,ALL,any").split(",") if v.strip()]


def main() -> int:
    from . import config
    from .db import _connect

    client = NoonClient(NoonCredentials.from_json(config._require("NOON_CREDENTIALS_JSON"))).login()
    with _connect(config.database_url()) as conn:
        known = {r[0].upper() for r in conn.execute("select sku from public.products").fetchall()}
    lines = ["| noon_status asked | rows | new to the site | noon_status in report | is_active in report |",
             "|---|---|---|---|---|"]
    for v in VALUES:
        header = None
        for _ in range(8):  # Noon allows few catalog reports in a row: wait as long as it says, then ask again
            try:
                header, rows = run_export(client, "noon_catalog_catalogexport", {"country": COUNTRY, "noon_status": v},
                                          timeout_s=1500)
                break
            except (ExportFailed, NoonError) as exc:
                msg = str(exc)
                if "Ratelimit" not in msg:
                    lines.append(f"| {v} | ❌ {msg[:300].replace('|', '/')} | | | |")
                    break
                print("rate limit: " + msg[msg.find("Ratelimit"):][:200], flush=True)
                m = re.search(r"(\d+)\s*s", msg[msg.find("Ratelimit"):])
                time.sleep(min(1800, int(m.group(1)) + 30) if m else 600)
        if header is None:
            continue
        recs = as_dicts(header, rows)
        col = next((c for c in ("sku_child", "sku", "psku_code") if recs and c in recs[0]), None)
        new = sum(1 for r in recs if col and r.get(col, "").strip().upper() not in known)
        st = collections.Counter(pick(r, "noon_status") or "-" for r in recs)
        act = collections.Counter(pick(r, "is_active") or "-" for r in recs)
        fmt = lambda c: ", ".join(f"{k}: {n}" for k, n in c.most_common(8))  # noqa: E731
        lines.append(f"| {v} | {len(recs)} | {new} | {fmt(st)} | {fmt(act)} |")
        print(lines[-1], flush=True)
    out = "\n".join(lines) + "\n"
    if os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as fh:
            fh.write(out)
    print(out)
    return 0


if __name__ == "__main__":
    sys.exit(main())
