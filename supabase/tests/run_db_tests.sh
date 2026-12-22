#!/usr/bin/env bash
# Local database tests (Linux/WSL with PostgreSQL 16 + PostGIS installed).
# Creates a throwaway database "dg_test", loads the Supabase stand-in and migrations 0001-0004, 0006 and 0008-0011
# (0005 needs pg_cron, which only Supabase has), then runs pytest.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
DB=${DB:-dg_test}
dropdb --if-exists -U postgres "$DB"; createdb -U postgres "$DB"
for r in anon authenticated service_role; do psql -qU postgres -d "$DB" -c "drop role if exists $r" >/dev/null 2>&1 || true; done
cat "$HERE/00_local_stub.sql" "$HERE"/../migrations/000[1-4]_*.sql "$HERE"/../migrations/0006_*.sql "$HERE"/../migrations/0008_*.sql "$HERE"/../migrations/0009_*.sql "$HERE"/../migrations/0010_*.sql "$HERE"/../migrations/0011_*.sql "$HERE"/../migrations/0012_*.sql | psql -qU postgres -v ON_ERROR_STOP=1 -d "$DB"
DB_URL="postgresql://postgres@127.0.0.1/$DB" python -m pytest -q "$HERE/test_db.py"
