#!/usr/bin/env bash
# HR screens against the real database: migrations + hr_seed.sql, PostgREST, a stand-in for Supabase auth,
# the production build, then a browser (hr_test.py).
#
#   PGHOST=localhost PGUSER=... PGPASSWORD=... bash web/test/e2e/run_hr.sh
#
# Needs: psql/createdb, python3 with playwright, node (npx vite). PostgREST: $POSTGREST, else on PATH, else downloaded.
# Chrome: $CHROME, else Playwright's own Chromium.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; WEB="$HERE/../.."; DBDIR="$WEB/../db"
DB="hr_e2e_$$"; WORK="$(mktemp -d)"; PIDS=()
cleanup() { for p in "${PIDS[@]}"; do kill "$p" 2>/dev/null || true; done; dropdb --if-exists "$DB" >/dev/null 2>&1 || true; }
trap cleanup EXIT

PGRST="${POSTGREST:-$(command -v postgrest || true)}"
if [ -z "$PGRST" ]; then
  curl -fsSL https://github.com/PostgREST/postgrest/releases/download/v12.2.3/postgrest-v12.2.3-linux-static-x64.tar.xz | tar -xJ -C "$WORK"
  PGRST="$WORK/postgrest"
fi

createdb "$DB"
PSQL=(psql -X -q -v ON_ERROR_STOP=1 -d "$DB")
"${PSQL[@]}" -f "$DBDIR/tests/00_supabase_stub.sql"
for f in "$DBDIR"/migrations/*.sql; do "${PSQL[@]}" -f "$f" >/dev/null; done
"${PSQL[@]}" -f "$HERE/hr_seed.sql"
psql -X -q -d "$DB" -c "do \$\$ begin if not exists (select 1 from pg_roles where rolname = 'authenticator') then
  create role authenticator noinherit; end if; end \$\$; alter role authenticator login password 'e2e'; grant anon, authenticated, service_role to authenticator;"

SECRET="e2e-test-secret-e2e-test-secret-e2e-test-secret"
cat > "$WORK/pgrst.conf" <<CONF
db-uri = "postgres://authenticator:e2e@${PGHOST:-localhost}:${PGPORT:-5432}/$DB"
db-schemas = "public"
db-anon-role = "anon"
jwt-secret = "$SECRET"
server-port = 3300
db-max-rows = 1000
CONF
"$PGRST" "$WORK/pgrst.conf" > "$WORK/pgrst.log" 2>&1 & PIDS+=($!)

(cd "$WEB" && VITE_SUPABASE_URL=http://127.0.0.1:4180 VITE_SUPABASE_KEY=e2e-anon npx vite build --outDir "$WORK/dist" --emptyOutDir >/dev/null)
E2E_USERS='{"admin@test":"00000000-0000-0000-0000-0000000000a1","emp@test":"00000000-0000-0000-0000-00000000e201"}' \
  python3 "$HERE/stack.py" "$WORK/dist" > "$WORK/stack.log" 2>&1 & PIDS+=($!)
for i in $(seq 1 30); do curl -fs http://127.0.0.1:3300/ >/dev/null 2>&1 && curl -fs http://127.0.0.1:4180/ >/dev/null 2>&1 && break; sleep 1; done

E2E_DB="$DB" python3 "$HERE/hr_test.py" || { echo "--- PostgREST log"; tail -20 "$WORK/pgrst.log"; exit 1; }
