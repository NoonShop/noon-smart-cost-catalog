# Shared by run_hr.sh and run_functions.sh (source it, then call start_stack).
# A throwaway database (all migrations + a seed), PostgREST, the production build served by stack.py
# (which stands in for Supabase auth and routes /functions/v1/<name> to the functions started here),
# and fakes.py standing in for GitHub and for the phones' push services.
#
# Needs: psql/createdb, python3 with playwright, node (npx vite); deno for functions.
# PostgREST: $POSTGREST, else on PATH, else downloaded. Chrome: $CHROME, else Playwright's own Chromium.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; WEB="$HERE/../.."; DBDIR="$WEB/../db"; FNDIR="$WEB/../supabase/functions"
DB="e2e_$$"; WORK="$(mktemp -d)"; PIDS=()
SECRET="e2e-test-secret-e2e-test-secret-e2e-test-secret"
cleanup() { for p in "${PIDS[@]}"; do kill "$p" 2>/dev/null || true; done; dropdb --if-exists "$DB" >/dev/null 2>&1 || true; }
trap cleanup EXIT
export E2E_DB="$DB" E2E_WORK="$WORK"

# start_stack <seed.sql> <users json: {"email": "uuid"}> [function names...]
start_stack() {
  local seed="$1" users="$2"; shift 2
  local pgrst="${POSTGREST:-$(command -v postgrest || true)}"
  if [ -z "$pgrst" ]; then
    curl -fsSL https://github.com/PostgREST/postgrest/releases/download/v12.2.3/postgrest-v12.2.3-linux-static-x64.tar.xz | tar -xJ -C "$WORK"
    pgrst="$WORK/postgrest"
  fi

  createdb "$DB"
  local psql=(psql -X -q -v ON_ERROR_STOP=1 -d "$DB")
  "${psql[@]}" -f "$DBDIR/tests/00_supabase_stub.sql"
  for f in "$DBDIR"/migrations/*.sql; do
    "${psql[@]}" -f "$f" >/dev/null 2>"$WORK/migration.err" || { echo "migration failed: $f"; cat "$WORK/migration.err"; exit 1; }
  done
  if [ "$seed" = "db-tests" ]; then
    # all of db/tests as the data: every feature has rows, the way run_tests.sh leaves them
    for t in "$DBDIR"/tests/1*_test.sql; do
      "${psql[@]}" -c "delete from app_private.page_cache" >/dev/null
      "${psql[@]}" -f "$t" >/dev/null 2>"$WORK/seed.err" || { echo "seed failed: $t"; cat "$WORK/seed.err"; exit 1; }
    done
    "${psql[@]}" -c "delete from app_private.page_cache" >/dev/null
  else
    "${psql[@]}" -f "$seed"
  fi
  psql -X -q -d "$DB" -c "do \$\$ begin if not exists (select 1 from pg_roles where rolname = 'authenticator') then
    create role authenticator noinherit; end if; end \$\$; alter role authenticator login password 'e2e'; grant anon, authenticated, service_role to authenticator;
    -- what Supabase gives the service role by default (the functions use it)
    grant all on all tables in schema public to service_role; grant all on all sequences in schema public to service_role;
    grant execute on all functions in schema public to service_role;"

  cat > "$WORK/pgrst.conf" <<CONF
db-uri = "postgres://authenticator:e2e@${PGHOST:-localhost}:${PGPORT:-5432}/$DB"
db-schemas = "public"
db-anon-role = "anon"
jwt-secret = "$SECRET"
server-port = 3300
db-max-rows = 1000
CONF
  "$pgrst" "$WORK/pgrst.conf" > "$WORK/pgrst.log" 2>&1 & PIDS+=($!)

  # functions, each on its own port, talking to the stack like they talk to Supabase on the server
  local fmap="{}" port=8101
  if [ $# -gt 0 ]; then
    python3 "$HERE/fakes.py" > "$WORK/fakes.log" 2>&1 & PIDS+=($!)
    export E2E_SERVICE_KEY; E2E_SERVICE_KEY="$(python3 "$HERE/stack.py" --service-key)"
    for fn in "$@"; do
      env -u GITHUB_WORKFLOW SUPABASE_URL=http://127.0.0.1:4180 SUPABASE_ANON_KEY=e2e-anon SUPABASE_SERVICE_ROLE_KEY="$E2E_SERVICE_KEY" \
        GITHUB_TOKEN=e2e-github GITHUB_REPO=e2e/repo GITHUB_API=http://127.0.0.1:4290 PUSH_SUBJECT=mailto:e2e@example.com \
        deno run --quiet --allow-net --allow-env --allow-read "$HERE/serve_fn.ts" "$port" "$FNDIR/$fn/index.ts" > "$WORK/fn-$fn.log" 2>&1 & PIDS+=($!)
      fmap="$(python3 -c "import json,sys; m=json.loads(sys.argv[1]); m[sys.argv[2]]=int(sys.argv[3]); print(json.dumps(m))" "$fmap" "$fn" "$port")"
      port=$((port + 1))
    done
  fi

  (cd "$WEB" && VITE_SUPABASE_URL=http://127.0.0.1:4180 VITE_SUPABASE_KEY=e2e-anon npx vite build --outDir "$WORK/dist" --emptyOutDir >/dev/null)
  E2E_USERS="$users" E2E_FUNCTIONS="$fmap" python3 "$HERE/stack.py" "$WORK/dist" > "$WORK/stack.log" 2>&1 & PIDS+=($!)
  for i in $(seq 1 60); do curl -fs http://127.0.0.1:3300/ >/dev/null 2>&1 && curl -fs http://127.0.0.1:4180/ >/dev/null 2>&1 && break; sleep 1; done
  for fn in $(python3 -c "import json,sys; print(' '.join(f'{k}:{v}' for k,v in json.loads(sys.argv[1]).items()))" "$fmap"); do
    for i in $(seq 1 90); do curl -s -o /dev/null -X OPTIONS "http://127.0.0.1:${fn#*:}/" && break; sleep 1; done
  done
}

# the logs, when a test fails
show_logs() { for f in "$WORK"/*.log; do echo "--- $(basename "$f")"; tail -15 "$f"; done; }
