#!/usr/bin/env bash
# End to end on one machine: a throwaway database with every migration, the real Edge Function handler served by
# Deno, and the real Rust client enrolling, sending a heartbeat, minutes, events and a screenshot.
# Needs: PostgreSQL (libpq env vars as for db/run_tests.sh), deno, cargo.   Run: bash agent/tests/e2e.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
DB="raqeeb_e2e_$$"
PORT="${E2E_PORT:-8787}"
SERVER=""
cleanup() {
  if [ -n "$SERVER" ]; then kill "$SERVER" 2>/dev/null || true; fi
  dropdb --if-exists "$DB" >/dev/null 2>&1 || true
}
trap cleanup EXIT

createdb "$DB"
PSQL=(psql -X -q -v ON_ERROR_STOP=1 -d "$DB")
"${PSQL[@]}" -f "$ROOT/db/tests/00_supabase_stub.sql"
for f in "$ROOT"/db/migrations/*.sql; do "${PSQL[@]}" -f "$f"; done
"${PSQL[@]}" -f "$ROOT/agent/tests/e2e_setup.sql"
CODE=$("${PSQL[@]}" -At -c "select v from e2e_code")
echo "enrollment code: $CODE"

export E2E_DATABASE_URL="postgres://${PGUSER:-postgres}:${PGPASSWORD:-}@${PGHOST:-localhost}:${PGPORT:-5432}/$DB"
E2E_PORT="$PORT" deno run --allow-net --allow-env --allow-read "$ROOT/agent/tests/e2e_server.ts" &
SERVER=$!
for _ in $(seq 1 90); do
  if curl -s -o /dev/null "http://localhost:$PORT/"; then break; fi
  sleep 1
done

cargo run -q --manifest-path "$ROOT/agent/Cargo.toml" -p raqeeb-core --example e2e -- "http://localhost:$PORT/agent" "$CODE"

echo '--- in the database ---'
"${PSQL[@]}" -At -c "select 'devices', count(*) from monitor.devices"
"${PSQL[@]}" -At -c "select 'minutes with an employee', count(*) from monitor.activity_minutes where employee_id is not null"
"${PSQL[@]}" -At -c "select 'events', string_agg(kind, ',' order by kind) from monitor.events"
"${PSQL[@]}" -At -c "select 'screenshots stored', count(*) from monitor.screenshots where stored"
"${PSQL[@]}" -At -c "select 'windows users', string_agg(win_name, ',') from monitor.device_users"
"${PSQL[@]}" -At -c "select 'agent memory (MB)', max(mem_mb_max) from monitor.device_health_daily"
