#!/usr/bin/env bash
# Every screen for five roles against the real database, filled by all of db/tests (screens_test.py). See stack.sh.
#
#   PGHOST=localhost PGUSER=... PGPASSWORD=... bash web/test/e2e/run_screens.sh
source "$(dirname "$0")/stack.sh"
start_stack db-tests '{"admin@test":"00000000-0000-0000-0000-0000000000a1","hr@test":"00000000-0000-0000-0000-0000000000c7","staff1@test":"00000000-0000-0000-0000-0000000000c8","editor@test":"00000000-0000-0000-0000-0000000000e1","supervisor@test":"00000000-0000-0000-0000-0000000000e7"}'
python3 "$HERE/screens_test.py" || { show_logs; exit 1; }
