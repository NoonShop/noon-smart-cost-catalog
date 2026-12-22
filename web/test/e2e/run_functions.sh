#!/usr/bin/env bash
# The server functions the site calls, run for real against the real database, through the site
# (functions_seed.sql + functions_test.py). See stack.sh.
#
#   PGHOST=localhost PGUSER=... PGPASSWORD=... bash web/test/e2e/run_functions.sh
source "$(dirname "$0")/stack.sh"
start_stack "$HERE/functions_seed.sql" \
  '{"admin@test":"00000000-0000-0000-0000-0000000000a1","editor@test":"00000000-0000-0000-0000-0000000000e1","syncer@test":"00000000-0000-0000-0000-0000000000e2"}' \
  noon-sync-product run-job backup-now sync-odoo push-send
python3 "$HERE/functions_test.py" || { show_logs; exit 1; }
