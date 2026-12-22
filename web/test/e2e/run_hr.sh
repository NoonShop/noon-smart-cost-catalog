#!/usr/bin/env bash
# HR screens in a browser against the real database (hr_seed.sql + hr_test.py). See stack.sh.
#
#   PGHOST=localhost PGUSER=... PGPASSWORD=... bash web/test/e2e/run_hr.sh
source "$(dirname "$0")/stack.sh"
start_stack "$HERE/hr_seed.sql" '{"admin@test":"00000000-0000-0000-0000-0000000000a1","emp@test":"00000000-0000-0000-0000-00000000e201"}'
python3 "$HERE/hr_test.py" || { show_logs; exit 1; }
