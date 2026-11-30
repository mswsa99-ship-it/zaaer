#!/usr/bin/env bash
# Tested against a disposable database with 0174 applied and 0175 absent.
set -euo pipefail
cd "$(dirname "$0")/../.."
DB="${1:?throwaway database required}"
[[ "$DB" =~ ^[a-z][a-z0-9_]*$ ]] || exit 2
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
psql -d "$DB" -v ON_ERROR_STOP=1 -c 'create publication supabase_realtime for table organizations with (publish = '\''insert, update, delete, truncate'\'')'
pg_dump -d "$DB" --schema-only --no-owner > "$TMP/before.sql"
# Intentionally no -1: the top-of-file guard must refuse before any DDL.
if psql -d "$DB" -v ON_ERROR_STOP=1 -f supabase/migrations/20261130060000_0175_realtime_tables_and_operator_scope_forward.sql > "$TMP/refusal.log" 2>&1; then cat "$TMP/refusal.log"; exit 1; fi
cat "$TMP/refusal.log"
grep -q 'unexpected table in supabase_realtime' "$TMP/refusal.log"
pg_dump -d "$DB" --schema-only --no-owner > "$TMP/after.sql"
# PG17 randomized dump guard keys are not schema data.
sed -i '/^\\restrict /d;/^\\unrestrict /d' "$TMP/before.sql" "$TMP/after.sql"
diff -u "$TMP/before.sql" "$TMP/after.sql"
psql -d "$DB" -Atc 'select pubname,pubinsert,pubupdate,pubdelete,pubtruncate from pg_publication where pubname='\''supabase_realtime'\''; select schemaname,tablename from pg_publication_tables where pubname='\''supabase_realtime'\'' order by 1,2'
echo 'PASS publication refusal leaves schema, publication membership and flags unchanged'
psql -d "$DB" -v ON_ERROR_STOP=1 -c 'drop publication supabase_realtime'
