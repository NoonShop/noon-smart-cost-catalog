#!/usr/bin/env bash
# Creates a throwaway database, applies all migrations on top of the
# Supabase stub, then runs the test scripts. Exits non-zero on any failure.
#
# Connection comes from standard libpq env vars (PGHOST, PGUSER, PGPASSWORD, ...).
set -euo pipefail

cd "$(dirname "$0")"
DB="noon_cost_catalog_test_$$"

cleanup() { dropdb --if-exists "$DB" >/dev/null 2>&1 || true; }
trap cleanup EXIT

createdb "$DB"
PSQL=(psql -X -q -v ON_ERROR_STOP=1 -d "$DB")

"${PSQL[@]}" -f tests/00_supabase_stub.sql
for f in migrations/*.sql; do
  echo "→ applying $f"
  "${PSQL[@]}" -f "$f"
done

for t in tests/1*_test.sql; do
  echo "→ running $t"
  # the heavy pages' kept copies (0083) are filled from the data at migration time: each test reads live data
  "${PSQL[@]}" -c "delete from app_private.page_cache" >/dev/null
  "${PSQL[@]}" -f "$t"
done
