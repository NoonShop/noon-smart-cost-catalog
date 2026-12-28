"""Check a Noon account's key without showing it: sign in, list the report types the key can export.

    NOON_CREDENTIALS_JSON=... python -m noon_catalog.noon_key_check   (prints a short Arabic report, exit 1 on failure)
"""
from __future__ import annotations

import os
import sys

from .noon_client import NoonClient, NoonCredentials, NoonError


def main() -> int:
    name = os.environ.get("ACCOUNT_NAME", "")
    raw = os.environ.get("NOON_CREDENTIALS_JSON", "")
    if not raw.strip():
        print(f"❌ {name}: السر مش موجود أو فاضي")
        return 1
    try:
        creds = NoonCredentials.from_json(raw)
        client = NoonClient(creds).login()
        cats = client.export_categories()
    except NoonError as exc:
        print(f"❌ {name}: {exc}")
        return 1
    names = sorted({str(c.get("code") or c.get("name") or c) for c in (cats or [])})
    print(f"✅ {name}: المفتاح شغال — دخل نون، والتقارير المسموحة: {len(names)}")
    for n in names[:40]:
        print(f"   - {n}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
