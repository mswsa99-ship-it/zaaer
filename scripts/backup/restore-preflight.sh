#!/usr/bin/env bash
# Dependency preflight before a restore (item 7.1): the target must offer every extension the dump needs,
# and the dump must not reference roles/schemas the target lacks in a way that would fail --exit-on-error.
# Usage: restore-preflight.sh <db.dump>   with BACKUP_TARGET_PGURI set. Read-only on the target.
set -euo pipefail
cd "$(dirname "$0")/../.."
source scripts/backup/lib.sh
DUMP="${1:-}"; [ -f "$DUMP" ] || backup_die "usage: restore-preflight.sh <db.dump>"
[ -n "${BACKUP_TARGET_PGURI:-}" ] || backup_die "BACKUP_TARGET_PGURI is not set"
backup_need_tool pg_restore; backup_need_tool psql
TOC=$(mktemp); trap 'rm -f "$TOC"' EXIT
pg_restore --list "$DUMP" > "$TOC" || backup_die "dump unreadable"
missing=0
while read -r ext; do
  [ -n "$ext" ] || continue
  ok=$(psql "$BACKUP_TARGET_PGURI" -XqAt -v ON_ERROR_STOP=1 -v e="$ext" <<'SQL'
select count(*) from pg_available_extensions where name = :'e';
SQL
)
  if [ "$ok" != "1" ]; then backup_log "ERROR: target lacks extension: $ext"; missing=1; fi
done < <(awk '$0 !~ /^;/ { for (i = 1; i < NF; i++) if ($i == "EXTENSION" && $(i+1) == "-") { print $(i+2); break } }' "$TOC" | sort -u)
[ "$missing" = "0" ] || backup_die "restore preflight failed: missing extensions"
backup_log "restore preflight ok: extensions available"

# Scope prerequisites. The backup holds only the proven schemas (public, auth, storage, supabase_migrations), so
# whatever the dump relies on outside them must already exist on the target, as it does on a hosted project:
#  - every role named in the dump's GRANT/REVOKE statements
#  - schema "extensions" with the extensions it needs (BACKUP_RESTORE_REQUIRE_EXTENSIONS, default "pgcrypto btree_gist"),
#    when the dump text refers to "extensions."
SQLTXT=$(mktemp); trap 'rm -f "$TOC" "$SQLTXT"' EXIT
pg_restore --schema-only -f "$SQLTXT" "$DUMP" || backup_die "dump unreadable"
need_roles=$(python3 - "$SQLTXT" <<'PYEOF'
import sys
roles = set()
for line in open(sys.argv[1], encoding="utf-8", errors="replace"):
    if not (line.startswith("GRANT ") or line.startswith("REVOKE ")):
        continue
    line = line.rstrip().rstrip(";")
    sep = " TO " if line.startswith("GRANT ") else " FROM "
    if sep not in line:
        continue
    for r in line.rsplit(sep, 1)[1].split(" GRANTED BY ")[0].split(","):
        r = r.strip().strip('"')
        if r and r.upper() not in ("PUBLIC", "CURRENT_USER", "SESSION_USER", "CURRENT_ROLE") and r.replace("_", "a").isalnum():
            roles.add(r)
print("\n".join(sorted(roles)))
PYEOF
)
miss=0
while read -r role; do
  [ -n "$role" ] || continue
  ok=$(psql "$BACKUP_TARGET_PGURI" -XqAt -v ON_ERROR_STOP=1 -v r="$role" <<'SQL'
select count(*) from pg_roles where rolname = :'r';
SQL
)
  if [ "$ok" != "1" ]; then backup_log "ERROR: target lacks role: $role"; miss=1; fi
done <<< "$need_roles"
if grep -q 'extensions\.' "$SQLTXT"; then
  for ext in ${BACKUP_RESTORE_REQUIRE_EXTENSIONS:-pgcrypto btree_gist}; do
    ok=$(psql "$BACKUP_TARGET_PGURI" -XqAt -v ON_ERROR_STOP=1 -v e="$ext" <<'SQL'
select count(*) from pg_extension e join pg_namespace n on n.oid = e.extnamespace where e.extname = :'e' and n.nspname = 'extensions';
SQL
)
    if [ "$ok" != "1" ]; then backup_log "ERROR: target lacks extension $ext in schema extensions"; miss=1; fi
  done
fi
[ "$miss" = "0" ] || backup_die "restore preflight failed: target is missing roles or extensions the backup relies on (see above)"
backup_log "restore preflight ok: roles and extensions schema available"
# The dump holds functions that need a UTF8 database (e.g. unicode normalization in unique indexes). Refuse other encodings by name.
enc=$(psql "$BACKUP_TARGET_PGURI" -XqAt -v ON_ERROR_STOP=1 -c "show server_encoding") || backup_die "cannot read target encoding"
[ "$enc" = "UTF8" ] || backup_die "restore preflight failed: target database encoding is $enc, must be UTF8"
backup_log "restore preflight ok: UTF8 target"
