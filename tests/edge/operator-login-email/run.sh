#!/usr/bin/env bash
# Requires PostgreSQL tools, node and installed project dependencies. Uses only a throwaway database.
set -euo pipefail
cd "$(dirname "$0")/../../.."
DB="${EDGE_TEST_DB:-operator_email_edge_test}"
[[ "$DB" =~ ^[a-z][a-z0-9_]*$ ]] || exit 2
source tests/sql/bootstrap.sh
bootstrap_db "$DB"
for f in supabase/migrations/*.sql; do psql -d "$DB" -v ON_ERROR_STOP=1 -q -1 -f "$f"; done
psql -d "$DB" -v ON_ERROR_STOP=1 -f tests/edge/operator-login-email/setup.sql
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
cp tests/edge/operator-login-email/harness.mjs "$TMP/"
node --input-type=module - "$TMP/bundle.mjs" <<'JS'
import {build} from 'esbuild';
import {resolve} from 'node:path';
await build({entryPoints:['supabase/functions/operator-set-login-email/index.ts'],bundle:true,platform:'node',format:'esm',outfile:process.argv[2],plugins:[{name:'test-imports',setup(b){b.onResolve({filter:/supabase-js/},()=>({path:resolve('tests/edge/operator-login-email/fakesb.mjs')}));b.onResolve({filter:/_shared\/keys\.ts$/},()=>({path:resolve('tests/edge/operator-login-email/fakekeys.mjs')}));}}]});
JS
EDGE_TEST_DB="$DB" node "$TMP/harness.mjs"
