#!/usr/bin/env bash
# Builds a throwaway local database from the migrations and runs the database tests.
#   tests/db/run.sh          migrations + tests
#   tests/db/run.sh --seed   migrations + seed data + tests
set -euo pipefail
shopt -s nullglob

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
DB="${NWTK_TEST_DB:-nwtk_test}"

pg() {
  # Runs psql as the postgres superuser, reading SQL from stdin.
  su postgres -c "psql -X -q -v ON_ERROR_STOP=1 -d $1"
}

su postgres -c "dropdb --if-exists $DB" >/dev/null
su postgres -c "createdb $DB"

pg "$DB" < "$ROOT/tests/db/supabase_stubs.sql"

for f in "$ROOT"/supabase/migrations/*.sql; do
  case "$f" in
    *_cron_schedules.sql) continue ;;  # pg_cron only exists on Supabase
  esac
  echo "migrate  $(basename "$f")"
  pg "$DB" < "$f"
done

if [[ "${1:-}" == "--seed" ]]; then
  echo "seed     supabase/seed.sql"
  pg "$DB" < "$ROOT/supabase/seed.sql"
fi

pg "$DB" < "$ROOT/tests/db/helpers.sql"

pass=0
fail=0
for t in "$ROOT"/tests/db/test_*.sql; do
  if out=$(pg "$DB" < "$t" 2>&1); then
    echo "PASS     $(basename "$t")"
    pass=$((pass + 1))
  else
    echo "FAIL     $(basename "$t")"
    echo "$out" | sed 's/^/         /'
    fail=$((fail + 1))
  fi
done

echo
echo "$pass passed, $fail failed"
[[ $fail -eq 0 ]]
