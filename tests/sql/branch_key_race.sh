#!/usr/bin/env bash
# COMPOSED CANDIDATE (9902 advisory + 9903 trigger backstop + category RPC pre-read, 64-bit namespaced keys)
# qualification harness — one consolidated artifact, real PostgreSQL, live sessions, independent connection
# barriers (pg_stat_activity polling; never fixed sleeps where ordering matters). Runs on a database carrying
# all migrations (0163 seasons, 0164 branch key); the 0164 migration is already applied by run.sh, then probes:
#   T0  four triggers exist and are enabled: 2 rate-table keys + the split category pair (UPDATE gated by the
#       verified WHEN clause on branch_id/archived_at, INSERT/DELETE unconditional).
#   T1  a direct SQL UPDATE during the REAL full-length apply blocks on the branch key and lands after.
#   T2  P5 row-holder under triggers: bounded season_busy, atomic refusal, success after the holder commits.
#   T3  direct phantom upsert into an emptied cell during a FULL-LENGTH apply (season price bumped first so
#       every cell changes — the v3 harness's tiny 2-cell re-apply was finance's repair, now built in).
#   T4  opposite-order multi-branch direct transactions with DISTINGUISHABLE values (41000-pair vs 42000-pair):
#       exactly one deadlock victim; both cells end uniform (the survivor committed whole).
#   T5  TRUNCATE during a full-length apply waits and runs after.
#   T6  THE INVERSION with finance's real barrier (poll pg_stat_activity for the holder's pg_sleep, markers
#       LOCKED/COMMITTING/DONE): FOR UPDATE tuple (no trigger) then keyed UPDATE vs the apply holding the key.
#       Contract: exactly one victim either direction, bounded, whole — deadlock-freedom is NOT asserted.
#   T7  64-bit regression: derive the OLD 32-bit colliding uuid pair, show the 64-bit keys differ and a locker
#       on one does NOT delay a locker on the other (<1s), while the same key still serializes (>1.5s).
#   T8  category scope: (a) direct ARCHIVE during a full apply waits and lands after (ordering proof on the
#       archived category's cell); (b) a RENAME does NOT wait (WHEN clause verified against fn_season_plan's
#       inputs: branch_id + archived_at only); (c) a direct BRANCH MOVE takes both keys in canonical order,
#       waits, and lands after.
#   T9  bulk apply-first / bulk-first: (a) a multi-row DELETE holding branch B's key queues behind the
#       running apply on branch A's key — proved by REPEATED wait sampling (pg_locks ungranted advisory,
#       sampled for the bulk's whole lifetime) and COMPLETION ORDER (recorded end timestamps: the apply ends
#       no later than the bulk), never by elapsed-time thresholds; both complete, no deadlock;
#       (b) bulk-first: the apply gets bounded season_busy, the bulk commits whole, the re-apply succeeds
#       (finance's audit-chain shape, standalone).
#   T10 pre-lock denials, individually proved while the branch key is DEMONSTRABLY HELD: (a) a supervisor
#       without the rates grant and (b) a manager with membership on another branch only (owner role bypasses membership — finance) are each refused
#       FORBIDDEN in <1.5s on fn_season_apply; (c) control: a valid caller waits ~2s and gets season_busy
#       (finance: 2065ms). Archive function (0132 body): (d) a supervisor without the definitions page-edit
#       grant is refused at the page gate in <1.5s, (e) a foreign-branch owner is refused at fn_require_branch
#       in <1.5s, (f) a missing id gets NOT_FOUND in <1.5s — the 0132 observable denial/NOT_FOUND ordering is
#       preserved and none of them touch the lock; (g) a concurrent unkeyed change (rename, row lock only)
#       between the scope read and the FOR UPDATE re-select is absorbed: the archive waits on the row lock and
#       completes against the latest committed row; (h/i) the stale-scope race central confirmed: a
#       barrier-backed concurrent branch MOVE between the plain scope read and the locked re-select, caller
#       authorized on the OLD branch only — both fn_admin_archive_definition and fn_admin_upsert_room_category
#       must refuse atomically (VERSION_CONFLICT, 40001) after the re-select comparison, with no write and no
#       audit row, and never re-key to the new branch while holding the row lock.
#   T11 cap measurement only: a 5000-cell apply (8 categories x 625 nights) is measured, plus a writer queued
#       behind it. No cap change — numbers for central's write-cap decision.
# The executor inspects outputs and lock samples — the exit code is a pointer, not the proof.
# Fixtures are invented and deleted at the end; org/branch/staff shells stay (fn_guard_last_owner; throwaway DB).
# Usage: branch_key_race.sh <database>
set -uo pipefail
DB="${1:?database name}"
cd "$(dirname "$0")"
# the 0164 migration is already applied by run.sh (all migrations run first); nothing is applied here

ORG=70000000-0000-0000-0000-000000000904
BRANCH=70000000-0000-0000-0000-000000000915
BRANCHB=70000000-0000-0000-0000-000000000916
CAT=70000000-0000-0000-0000-000000000925
CATB=70000000-0000-0000-0000-000000000926
OWNER=70000000-0000-0000-0000-000000000934
SUP=70000000-0000-0000-0000-000000000935
OWNER3=70000000-0000-0000-0000-000000000936
OWNER2=70000000-0000-0000-0000-000000000937
BIGSEASON=70000000-0000-0000-0000-000000000944
SMALLSEASON=70000000-0000-0000-0000-000000000954
INVERSEASON=70000000-0000-0000-0000-000000000964
CAPSEASON=70000000-0000-0000-0000-000000000974
T="${TMPDIR:-/tmp}/branch-composed-race.$$"
mkdir -p "$T"

psql -d "$DB" -v ON_ERROR_STOP=1 -q <<SQL
insert into organizations(id, name_ar) values ('$ORG', 'فندق الزناد');
insert into branches(id, organization_id, name_ar) values ('$BRANCH', '$ORG', 'فرع الزناد أ'), ('$BRANCHB', '$ORG', 'فرع الزناد ب');
insert into staff_profiles(id, auth_user_id, organization_id, full_name, email, role) values
  ('$OWNER', '$OWNER', '$ORG', 'مالك الزناد', 'trig@test.local', 'owner'),
  ('$SUP', '$SUP', '$ORG', 'مشرف الزناد', 'sup3@test.local', 'supervisor'),
  ('$OWNER3', '$OWNER3', '$ORG', 'مالك الزناد الثالث', 'own3@test.local', 'manager'),
  ('$OWNER2', '$OWNER2', '$ORG', 'مالك الزناد الثاني', 'own2@test.local', 'manager');
insert into branch_memberships(staff_id, branch_id) values ('$OWNER', '$BRANCH'), ('$OWNER', '$BRANCHB'), ('$SUP', '$BRANCH'), ('$OWNER3', '$BRANCHB'), ('$OWNER2', '$BRANCH');
insert into room_categories(id, organization_id, branch_id, name_ar, base_capacity, max_capacity, base_price_halalas, price_mode) values
  ('$CAT', '$ORG', '$BRANCH', 'نوع الزناد', 2, 3, 20000, 'unified'),
  ('$CATB', '$ORG', '$BRANCHB', 'نوع الزناد ب', 2, 3, 20000, 'unified');
insert into room_categories(id, organization_id, branch_id, name_ar, base_capacity, max_capacity, base_price_halalas, price_mode)
select gen_random_uuid(), '$ORG', '$BRANCH', 'نوع الزناد ' || i, 2, 3, 20000, 'unified' from generate_series(1, 7) i;
insert into season_rules(id, organization_id, branch_id, name, from_date, to_date, price_halalas, min_stay)
select '$BIGSEASON', '$ORG', '$BRANCH', 'موسم الزناد', fn_branch_today('$BRANCH') + 15, fn_branch_today('$BRANCH') + 614, 25000, 2;
insert into season_rules(id, organization_id, branch_id, name, from_date, to_date, price_halalas, min_stay)
select '$SMALLSEASON', '$ORG', '$BRANCH', 'موسم الزناد الصغير', fn_branch_today('$BRANCH') + 620, fn_branch_today('$BRANCH') + 660, 27000, 2;
insert into season_rules(id, organization_id, branch_id, name, from_date, to_date, price_halalas)
select '$INVERSEASON', '$ORG', '$BRANCH', 'موسم الانعكاس', fn_branch_today('$BRANCH') + 900, fn_branch_today('$BRANCH') + 901, 27000;
insert into season_rules(id, organization_id, branch_id, name, from_date, to_date, price_halalas)
select '$CAPSEASON', '$ORG', '$BRANCH', 'موسم القياس', fn_branch_today('$BRANCH') + 950, fn_branch_today('$BRANCH') + 1574, 29000;
SQL
LOGIN="do \$lg\$ begin perform set_config('request.jwt.claim.sub', '$OWNER', false); perform set_config('request.jwt.claims', json_build_object('sub', '$OWNER', 'email', 'trig@test.local')::text, false); end \$lg\$;"
LOGIN_SUP="do \$lg\$ begin perform set_config('request.jwt.claim.sub', '$SUP', false); perform set_config('request.jwt.claims', json_build_object('sub', '$SUP', 'email', 'sup3@test.local')::text, false); end \$lg\$;"
LOGIN_OWN3="do \$lg\$ begin perform set_config('request.jwt.claim.sub', '$OWNER3', false); perform set_config('request.jwt.claims', json_build_object('sub', '$OWNER3', 'email', 'own3@test.local')::text, false); end \$lg\$;"
LOGIN_OWN2="do \$lg\$ begin perform set_config('request.jwt.claim.sub', '$OWNER2', false); perform set_config('request.jwt.claims', json_build_object('sub', '$OWNER2', 'email', 'own2@test.local')::text, false); end \$lg\$;"
D1=$(psql -d "$DB" -tAq -c "select fn_branch_today('$BRANCH') + 15")
D6A=$(psql -d "$DB" -tAq -c "select fn_branch_today('$BRANCH') + 900")
D6B=$(psql -d "$DB" -tAq -c "select fn_branch_today('$BRANCH') + 901")
FAIL=0
now() { date +%s%N; }
wait_apply_active() { for i in $(seq 1 80); do psql -d "$DB" -tAq -c "select 1 from pg_stat_activity where query ilike '%fn_season_apply%' and state = 'active' and pid <> pg_backend_pid();" 2>/dev/null | grep -q 1 && return 0; sleep 0.05; done; return 1; }

echo "== T0: trigger health — 4 triggers (2 rate + 2 category), all enabled"
T0=$(psql -d "$DB" -tAq -c "select string_agg(x, ',' order by x) from (select c.relname::text || '.' || t.tgname::text || ':' || t.tgenabled::text as x from pg_trigger t join pg_class c on c.oid = t.tgrelid where ((c.relname in ('rate_calendar','rate_restrictions') and t.tgname = 'aa_rate_branch_key') or (c.relname = 'room_categories' and t.tgname like 'aa_category_scope_key%')) and not t.tgisinternal) s;")
echo "-- triggers: $T0"
[ "$T0" = "rate_calendar.aa_rate_branch_key:O,rate_restrictions.aa_rate_branch_key:O,room_categories.aa_category_scope_key_insdel:O,room_categories.aa_category_scope_key_upd:O" ] || { echo "FAIL T0: trigger set missing/disabled"; FAIL=1; }

echo "== T11 (first, pristine 8 categories): cap MEASUREMENT at exactly 5000 cells — no cap change"
S=$(now); CAP_PREVIEW=$(psql -d "$DB" -tAq -c "$LOGIN select fn_season_preview(jsonb_build_object('season_id', '$CAPSEASON'))->>'digest';" 2>&1); E=$(now)
echo "-- preview ok in $(( (E - S) / 1000000 ))ms (digest ${CAP_PREVIEW:0:12}…)"
case "$CAP_PREVIEW" in *ERROR*) echo "FAIL T11: 5000-cell preview refused"; FAIL=1;; esac
S=$(now); CAP_APPLY=$(psql -d "$DB" -tAq -c "$LOGIN select fn_season_apply(jsonb_build_object('season_id', '$CAPSEASON', 'expected_digest', '$CAP_PREVIEW', 'overwrite', true))::text;" 2>&1); E=$(now)
CAP_MS=$(( (E - S) / 1000000 ))
echo "-- apply: ${CAP_MS}ms :: $(echo "$CAP_APPLY" | head -1 | cut -c1-160)"
case "$CAP_APPLY" in *'"ok": true'*|*'"ok":true'*) ;; *) echo "FAIL T11: 5000-cell apply did not complete"; FAIL=1;; esac
# a writer queued behind a second full apply of the same size (the cell exists before the apply starts)
psql -d "$DB" -q -c "update season_rules set price_halalas = 29100 where id = '$CAPSEASON';"
psql -d "$DB" -q -c "$LOGIN select fn_rate_calendar_set(jsonb_build_object('branch_id', '$BRANCH', 'cells', jsonb_build_array(jsonb_build_object('category_id', '$CAT', 'night', '$D1'::date + 1600)), 'price_halalas', 30000, 'reason', 'خلية القياس'))->>'changed';" > /dev/null
CAP_DG2=$(psql -d "$DB" -tAq -c "$LOGIN select fn_season_preview(jsonb_build_object('season_id', '$CAPSEASON'))->>'digest';")
psql -d "$DB" -tAq -c "$LOGIN select fn_season_apply(jsonb_build_object('season_id', '$CAPSEASON', 'expected_digest', '$CAP_DG2', 'overwrite', true))::text;" > "$T/t11-apply.out" 2>&1 &
APPLY_PID=$!
wait_apply_active
S=$(now); psql -d "$DB" -q -c "update rate_calendar set price_halalas = 31100 where category_id = '$CAT' and night = '$D1'::date + 1600;" > "$T/t11-writer.out" 2>&1; E=$(now)
wait "$APPLY_PID"
echo "-- writer queued behind a 5000-cell apply waited $(( (E - S) / 1000000 ))ms; apply: $(grep -v '^$' "$T/t11-apply.out" | tail -1 | cut -c1-120)"

echo "== T1: direct UPDATE without the key BLOCKS during the real 4800-cell apply and lands after"
psql -d "$DB" -q -c "$LOGIN select fn_rate_calendar_set(jsonb_build_object('branch_id', '$BRANCH', 'cells', jsonb_build_array(jsonb_build_object('category_id', '$CAT', 'night', '$D1'::date + 20)), 'price_halalas', 30000, 'reason', 'خلية مباشرة'))->>'changed';" > /dev/null
BIGDIGEST=$(psql -d "$DB" -tAq -c "$LOGIN select fn_season_preview(jsonb_build_object('season_id', '$BIGSEASON'))->>'digest';")
psql -d "$DB" -tAq -c "$LOGIN select fn_season_apply(jsonb_build_object('season_id', '$BIGSEASON', 'expected_digest', '$BIGDIGEST', 'overwrite', true))::text;" > "$T/t1-apply.out" 2>&1 &
APPLY_PID=$!
wait_apply_active
sleep 0.3   # the apply is underway and holds the branch key
S=$(now); psql -d "$DB" -q -c "update rate_calendar set price_halalas = 33500 where category_id = '$CAT' and night = '$D1'::date + 20;" > "$T/t1-direct.out" 2>&1; RC1=$?; E=$(now)
T1_MS=$(( (E - S) / 1000000 ))
wait "$APPLY_PID"
OUT_T1=$(grep -v '^$' "$T/t1-apply.out" | tail -1)
VAL_T1=$(psql -d "$DB" -tAq -c "select price_halalas from rate_calendar where category_id = '$CAT' and night = '$D1'::date + 20;")
VAL_T1B=$(psql -d "$DB" -tAq -c "select price_halalas from rate_calendar where category_id = '$CAT' and night = '$D1'::date + 21;")
echo "-- apply said: $OUT_T1"
echo "-- direct writer (no key in its code): exit $RC1, waited ~${T1_MS}ms; contested cell: $VAL_T1 (must be 33500); a season-only cell: $VAL_T1B (must be 25000)"
case "$OUT_T1" in *'"ok": true'*|*'"ok":true'*) ;; *) echo "FAIL T1: the real apply did not complete"; FAIL=1;; esac
[ "$RC1" = "0" ] && [ "$VAL_T1" = "33500" ] && [ "$VAL_T1B" = "25000" ] || { echo "FAIL T1: writes not intact or not ordered"; FAIL=1; }
[ "$T1_MS" -gt 1500 ] || echo "NOTE T1: the direct writer barely waited (${T1_MS}ms) — did it really block on the key? inspect"

echo "== T2: P5 re-run under triggers — hand UPDATE takes the key itself; bounded season_busy, atomic, then success"
psql -d "$DB" -q -c "$LOGIN select fn_rate_calendar_set(jsonb_build_object('branch_id', '$BRANCH', 'cells', jsonb_build_array(jsonb_build_object('category_id', '$CAT', 'night', '$D1'::date + 630)), 'price_halalas', 30000, 'reason', 'خلية حامل الزناد'))->>'changed';" > /dev/null
DIG2=$(psql -d "$DB" -tAq -c "$LOGIN select fn_season_preview(jsonb_build_object('season_id', '$SMALLSEASON'))->>'digest';")
psql -d "$DB" -q > "$T/t2-holder.out" 2>&1 <<SQL &
begin;
update rate_calendar set price_halalas = price_halalas + 1 where category_id = '$CAT' and night = '$D1'::date + 630;
select pg_sleep(4);
commit;
SQL
PID2=$!
sleep 0.5   # the holder now holds the branch key THROUGH ITS TRIGGER
S=$(now); OUT_T2=$(psql -d "$DB" -tAq -c "$LOGIN select fn_season_apply(jsonb_build_object('season_id', '$SMALLSEASON', 'expected_digest', '$DIG2', 'overwrite', true))::text;" 2>&1); E=$(now)
wait "$PID2"
T2_MS=$(( (E - S) / 1000000 ))
T2_DLOCK=$(grep -c 'deadlock detected' "$T/t2-holder.out" || true)
T2_SEA=$(psql -d "$DB" -tAq -c "select coalesce((select price_halalas::text from rate_calendar where category_id = '$CAT' and night = '$D1'::date + 641), '-');")
echo "-- apply said after ~${T2_MS}ms: $(echo "$OUT_T2" | head -1); holder deadlock errors: $T2_DLOCK; a season-only night: $T2_SEA (must be -)"
case "$OUT_T2" in *"VALIDATION: season_busy"*) ;; *) echo "FAIL T2: expected bounded season_busy"; FAIL=1;; esac
[ "$T2_MS" -lt 3500 ] || { echo "FAIL T2: unbounded wait (${T2_MS}ms)"; FAIL=1; }
[ "$T2_DLOCK" = "0" ] || { echo "FAIL T2: the holder hit a deadlock"; FAIL=1; }
[ "$T2_SEA" = "-" ] || { echo "FAIL T2: the refused apply wrote (no atomic rollback)"; FAIL=1; }
DIG2B=$(psql -d "$DB" -tAq -c "$LOGIN select fn_season_preview(jsonb_build_object('season_id', '$SMALLSEASON'))->>'digest';")
OUT_T2B=$(psql -d "$DB" -tAq -c "$LOGIN select fn_season_apply(jsonb_build_object('season_id', '$SMALLSEASON', 'expected_digest', '$DIG2B', 'overwrite', true))::text;" 2>&1)
echo "-- after the holder commits, the same apply says: $(echo "$OUT_T2B" | head -1)"
case "$OUT_T2B" in *'"ok": true'*|*'"ok":true'*) ;; *) echo "FAIL T2: the apply did not succeed once the holder released"; FAIL=1;; esac

echo "== T3: direct phantom upsert into an emptied cell during a FULL-LENGTH apply (season price bumped first)"
psql -d "$DB" -q -c "update season_rules set price_halalas = 25500 where id = '$BIGSEASON';"
psql -d "$DB" -q -c "delete from rate_calendar where category_id = '$CAT' and night = '$D1'::date + 30;"  # one BIGSEASON cell back to empty
DIG3=$(psql -d "$DB" -tAq -c "$LOGIN select fn_season_preview(jsonb_build_object('season_id', '$BIGSEASON'))->>'digest';")
psql -d "$DB" -tAq -c "$LOGIN select fn_season_apply(jsonb_build_object('season_id', '$BIGSEASON', 'expected_digest', '$DIG3', 'overwrite', true))::text;" > "$T/t3-apply.out" 2>&1 &
APPLY_PID=$!
wait_apply_active
sleep 0.3   # the apply holds the branch key from before its digest recompute; the upsert's trigger must wait
S=$(now); psql -d "$DB" -q -c "insert into rate_calendar(organization_id, branch_id, category_id, night, price_halalas, updated_by) values ('$ORG', '$BRANCH', '$CAT', '$D1'::date + 30, 31800, '$OWNER') on conflict (category_id, night) do update set price_halalas = 31800, updated_by = '$OWNER';" > "$T/t3-insert.out" 2>&1; RC3=$?; E=$(now)
T3_MS=$(( (E - S) / 1000000 ))
wait "$APPLY_PID"
OUT_T3=$(grep -v '^$' "$T/t3-apply.out" | tail -1)
VAL_T3=$(psql -d "$DB" -tAq -c "select price_halalas from rate_calendar where category_id = '$CAT' and night = '$D1'::date + 30;")
echo "-- apply said: $OUT_T3; phantom upsert: exit $RC3 after ~${T3_MS}ms; the cell now: $VAL_T3 (must be 31800: the upsert waited on the key and landed last)"
case "$OUT_T3" in *'"ok": true'*|*'"ok":true'*) ;; *) echo "FAIL T3: apply did not complete"; FAIL=1;; esac
[ "$RC3" = "0" ] || { echo "FAIL T3: the phantom upsert errored"; FAIL=1; }
[ "$VAL_T3" = "31800" ] || { echo "FAIL T3: the phantom write did not order after the apply (cell $VAL_T3)"; FAIL=1; }
[ "$T3_MS" -gt 1500 ] || echo "NOTE T3: the phantom barely waited (${T3_MS}ms) — inspect whether the apply was really full-length"

echo "== T4: opposite-order multi-branch direct transactions, distinguishable values — exactly one victim, uniform pair"
psql -d "$DB" -q -c "$LOGIN select fn_rate_calendar_set(jsonb_build_object('branch_id', '$BRANCH', 'cells', jsonb_build_array(jsonb_build_object('category_id', '$CAT', 'night', '$D1'::date + 100)), 'price_halalas', 40000, 'reason', 'متعدد أ'))->>'changed';" > /dev/null
psql -d "$DB" -q -c "$LOGIN select fn_rate_calendar_set(jsonb_build_object('branch_id', '$BRANCHB', 'cells', jsonb_build_array(jsonb_build_object('category_id', '$CATB', 'night', '$D1'::date + 100)), 'price_halalas', 40000, 'reason', 'متعدد ب'))->>'changed';" > /dev/null
psql -d "$DB" -q > "$T/t4-ab.out" 2>&1 <<SQL &
\set ON_ERROR_STOP on
begin;
update rate_calendar set price_halalas = 41000 where category_id = '$CAT' and night = '$D1'::date + 100;
select pg_sleep(2);
update rate_calendar set price_halalas = 41000 where category_id = '$CATB' and night = '$D1'::date + 100;
select 'AB-COMMITTING';
commit;
select 'AB-DONE';
SQL
PIDAB=$!
sleep 0.4
psql -d "$DB" -q > "$T/t4-ba.out" 2>&1 <<SQL &
\set ON_ERROR_STOP on
begin;
update rate_calendar set price_halalas = 42000 where category_id = '$CATB' and night = '$D1'::date + 100;
select pg_sleep(2);
update rate_calendar set price_halalas = 42000 where category_id = '$CAT' and night = '$D1'::date + 100;
select 'BA-COMMITTING';
commit;
select 'BA-DONE';
SQL
PIDBA=$!
wait "$PIDAB"; wait "$PIDBA"
T4_DLOCKS=$(cat "$T/t4-ab.out" "$T/t4-ba.out" | grep -c 'deadlock detected' || true)
T4_DONES=$(cat "$T/t4-ab.out" "$T/t4-ba.out" | grep -c -- '-DONE' || true)
T4A=$(psql -d "$DB" -tAq -c "select price_halalas from rate_calendar where category_id = '$CAT' and night = '$D1'::date + 100;")
T4B=$(psql -d "$DB" -tAq -c "select price_halalas from rate_calendar where category_id = '$CATB' and night = '$D1'::date + 100;")
echo "-- deadlock errors: $T4_DLOCKS (must be 1); DONE markers: $T4_DONES (must be 1); cells now: A=$T4A B=$T4B (must be one uniform pair: 41000/41000 or 42000/42000)"
[ "$T4_DLOCKS" = "1" ] && [ "$T4_DONES" = "1" ] || { echo "FAIL T4: expected exactly one victim and one whole commit"; FAIL=1; }
[ "$T4A" = "$T4B" ] && { [ "$T4A" = "41000" ] || [ "$T4A" = "42000" ]; } || { echo "FAIL T4: the surviving transaction did not commit whole (A=$T4A B=$T4B)"; FAIL=1; }

echo "== T5: TRUNCATE during a full-length apply (price bumped) waits and runs after"
psql -d "$DB" -q -c "update season_rules set price_halalas = 24500 where id = '$BIGSEASON';"
DIG5=$(psql -d "$DB" -tAq -c "$LOGIN select fn_season_preview(jsonb_build_object('season_id', '$BIGSEASON'))->>'digest';")
psql -d "$DB" -tAq -c "$LOGIN select fn_season_apply(jsonb_build_object('season_id', '$BIGSEASON', 'expected_digest', '$DIG5', 'overwrite', true))::text;" > "$T/t5-apply.out" 2>&1 &
APPLY_PID=$!
wait_apply_active
sleep 0.3
S=$(now); psql -d "$DB" -q -c "truncate rate_restrictions;" > "$T/t5-trunc.out" 2>&1; RC5=$?; E=$(now)
T5_MS=$(( (E - S) / 1000000 ))
wait "$APPLY_PID"
OUT_T5=$(grep -v '^$' "$T/t5-apply.out" | tail -1)
echo "-- apply said: $OUT_T5; truncate: exit $RC5 after ~${T5_MS}ms (must have waited)"
case "$OUT_T5" in *'"ok": true'*|*'"ok":true'*) ;; *) echo "FAIL T5: the apply did not complete against the truncate"; FAIL=1;; esac
[ "$RC5" = "0" ] && [ "$T5_MS" -gt 1000 ] || { echo "FAIL T5: the truncate interleaved or failed (exit $RC5, ${T5_MS}ms)"; FAIL=1; }

echo "== T6: THE INVERSION with the real barrier — FOR UPDATE tuple (no trigger) then keyed UPDATE vs the apply"
psql -d "$DB" -q -c "$LOGIN select fn_rate_calendar_set(jsonb_build_object('branch_id', '$BRANCH', 'cells', jsonb_build_array(jsonb_build_object('category_id', '$CAT', 'night', '$D6A')), 'price_halalas', 26000, 'reason', 'خلية الانعكاس'))->>'changed';" > /dev/null
psql -d "$DB" -q -c "$LOGIN select fn_rate_calendar_set(jsonb_build_object('branch_id', '$BRANCH', 'cells', jsonb_build_array(jsonb_build_object('category_id', '$CAT', 'night', '$D6B')), 'price_halalas', 26000, 'reason', 'خلية الانعكاس ٢'))->>'changed';" > /dev/null
DIG6=$(psql -d "$DB" -tAq -c "$LOGIN select fn_season_preview(jsonb_build_object('season_id', '$INVERSEASON', 'overwrite', true))->>'digest';")
psql -d "$DB" -q > "$T/t6-direct.out" 2>&1 <<SQL &
\set ON_ERROR_STOP on
begin;
select 'LOCKED' from rate_calendar where category_id = '$CAT' and night = '$D6A' for update;
select pg_sleep(1.0);
update rate_calendar set price_halalas = 34500 where category_id = '$CAT' and night = '$D6B';
select 'COMMITTING';
commit;
select 'DONE';
SQL
PID6=$!
for i in $(seq 1 250); do psql -d "$DB" -tAq -c "select 1 from pg_stat_activity where query like 'select pg_sleep(1.0)%' and state = 'active';" 2>/dev/null | grep -q 1 && break; sleep 0.02; done
S=$(now); OUT_T6=$(psql -d "$DB" -tAq -c "$LOGIN select fn_season_apply(jsonb_build_object('season_id', '$INVERSEASON', 'overwrite', true, 'expected_digest', '$DIG6'))::text;" 2>&1); E=$(now)
T6_MS=$(( (E - S) / 1000000 ))
wait "$PID6"
T6_DIRECT_DLOCK=$(grep -c 'deadlock detected' "$T/t6-direct.out" || true)
T6_DIRECT_DONE=$(grep -c '^ *DONE' "$T/t6-direct.out" || true)
echo "-- apply said after ~${T6_MS}ms: $(echo "$OUT_T6" | head -1)"
echo "-- direct side: deadlock errors: $T6_DIRECT_DLOCK; DONE markers: $T6_DIRECT_DONE"
T6_OK=0
case "$OUT_T6" in
  *"VALIDATION: season_busy"*) [ "$T6_DIRECT_DONE" = "1" ] && T6_OK=1 ;;
  *'"ok": true'*|*'"ok":true'*) [ "$T6_DIRECT_DLOCK" = "1" ] && T6_OK=1 ;;
esac
[ "$T6_OK" = "1" ] || { echo "FAIL T6: inversion not handled per contract (apply: $(echo "$OUT_T6" | head -1); direct dlock $T6_DIRECT_DLOCK done $T6_DIRECT_DONE)"; FAIL=1; }
[ "$T6_MS" -lt 8000 ] || { echo "FAIL T6: resolution took too long (${T6_MS}ms) — possible hang shape"; FAIL=1; }

echo "== T7: 64-bit regression — the OLD 32-bit colliding pair no longer couples under hashtextextended"
COLL=$(psql -d "$DB" -tAq -c "
with g as (select gen_random_uuid()::text u from generate_series(1, 400000))
select string_agg(u, ' ') from (select u from (select u, hashtext('rate_write:' || u) h, count(*) over (partition by hashtext('rate_write:' || u)) c from g) x where c > 1 order by h limit 2) s;")
set -- $COLL
if [ -n "${1:-}" ] && [ -n "${2:-}" ]; then
  KEYS=$(psql -d "$DB" -tAq -c "select (hashtextextended('rate_write:' || '$1', 9902) <> hashtextextended('rate_write:' || '$2', 9902))::text;")
  echo "-- old 32-bit colliding pair derived; their 64-bit keys differ: $KEYS (must be true)"
  [ "$KEYS" = "true" ] || { echo "FAIL T7: 64-bit keys collide on the 32-bit pair (astronomically unlikely — inspect)"; FAIL=1; }
  psql -d "$DB" -q > "$T/t7-holder.out" 2>&1 <<SQL &
begin; select pg_advisory_xact_lock(hashtextextended('rate_write:' || '$1', 9902)); select pg_sleep(2); commit;
SQL
  PID7=$!
  sleep 0.3
  S=$(now); psql -d "$DB" -q -c "select pg_advisory_xact_lock(hashtextextended('rate_write:' || '$2', 9902));" > /dev/null 2>&1; E=$(now)
  T7_FREE=$(( (E - S) / 1000000 ))
  S=$(now); psql -d "$DB" -q -c "select pg_advisory_xact_lock(hashtextextended('rate_write:' || '$1', 9902));" > /dev/null 2>&1; E=$(now)
  T7_SAME=$(( (E - S) / 1000000 ))
  wait "$PID7"
  echo "-- 64-bit: locker on the OTHER colliding uuid waited ${T7_FREE}ms (must be <1000: no false coupling); locker on the SAME uuid waited ${T7_SAME}ms (must be >1500: keys still serialize)"
  [ "$T7_FREE" -lt 1000 ] || { echo "FAIL T7: false coupling persists in 64-bit (${T7_FREE}ms)"; FAIL=1; }
  [ "$T7_SAME" -gt 1500 ] || { echo "FAIL T7: same-key serialization broken (${T7_SAME}ms)"; FAIL=1; }
else
  echo "FAIL T7: no 32-bit collision found in 400k draws (unexpected); rerun or widen"; FAIL=1
fi

echo "== T8a: direct category ARCHIVE during a full apply waits on the key and lands after (ordering proof)"
CATA=$(psql -d "$DB" -tAq -c "select id from room_categories where organization_id = '$ORG' and branch_id = '$BRANCH' and archived_at is null and id <> '$CAT' order by id limit 1;")
psql -d "$DB" -q -c "update season_rules set price_halalas = 23500 where id = '$BIGSEASON';"
DIG8=$(psql -d "$DB" -tAq -c "$LOGIN select fn_season_preview(jsonb_build_object('season_id', '$BIGSEASON'))->>'digest';")
psql -d "$DB" -tAq -c "$LOGIN select fn_season_apply(jsonb_build_object('season_id', '$BIGSEASON', 'expected_digest', '$DIG8', 'overwrite', true))::text;" > "$T/t8-apply.out" 2>&1 &
APPLY_PID=$!
wait_apply_active
sleep 0.3
S=$(now); psql -d "$DB" -q -c "update room_categories set archived_at = now() where id = '$CATA';" > "$T/t8-arch.out" 2>&1; RC8=$?; E=$(now)
T8_MS=$(( (E - S) / 1000000 ))
wait "$APPLY_PID"
OUT_T8=$(grep -v '^$' "$T/t8-apply.out" | tail -1)
T8_ARCH=$(psql -d "$DB" -tAq -c "select (archived_at is not null)::text from room_categories where id = '$CATA';")
T8_CELL=$(psql -d "$DB" -tAq -c "select coalesce((select price_halalas::text from rate_calendar where category_id = '$CATA' and night = '$D1'::date + 40), '-');")
echo "-- apply said: $OUT_T8; archive: exit $RC8 after ~${T8_MS}ms; archived now: $T8_ARCH; the category's cell: $T8_CELL (must be 23500: the apply wrote it BEFORE the archive landed)"
case "$OUT_T8" in *'"ok": true'*|*'"ok":true'*) ;; *) echo "FAIL T8a: apply did not complete"; FAIL=1;; esac
[ "$RC8" = "0" ] && [ "$T8_ARCH" = "true" ] || { echo "FAIL T8a: the archive did not land"; FAIL=1; }
[ "$T8_MS" -gt 1500 ] || { echo "FAIL T8a: the archive did not wait on the key (${T8_MS}ms) — the category scope moved mid-apply"; FAIL=1; }
[ "$T8_CELL" = "23500" ] || { echo "FAIL T8a: ordering broken — the archived category's cell is $T8_CELL"; FAIL=1; }

echo "== T8b: category RENAME during a full apply does NOT wait (WHEN clause: name changes do not move the plan scope)"
CATR=$(psql -d "$DB" -tAq -c "select id from room_categories where organization_id = '$ORG' and branch_id = '$BRANCH' and archived_at is null and id <> '$CAT' order by id limit 1;")
psql -d "$DB" -q -c "update season_rules set price_halalas = 22500 where id = '$BIGSEASON';"
DIG8B=$(psql -d "$DB" -tAq -c "$LOGIN select fn_season_preview(jsonb_build_object('season_id', '$BIGSEASON'))->>'digest';")
psql -d "$DB" -tAq -c "$LOGIN select fn_season_apply(jsonb_build_object('season_id', '$BIGSEASON', 'expected_digest', '$DIG8B', 'overwrite', true))::text;" > "$T/t8b-apply.out" 2>&1 &
APPLY_PID=$!
wait_apply_active
sleep 0.3
S=$(now); psql -d "$DB" -q -c "update room_categories set name_ar = name_ar || ' معدل' where id = '$CATR';" > "$T/t8b-rename.out" 2>&1; RC8B=$?; E=$(now)
T8B_MS=$(( (E - S) / 1000000 ))
wait "$APPLY_PID"
OUT_T8B=$(grep -v '^$' "$T/t8b-apply.out" | tail -1)
echo "-- apply said: $OUT_T8B; rename: exit $RC8B after ~${T8B_MS}ms (must be <1000: the WHEN clause keeps renames off the key)"
case "$OUT_T8B" in *'"ok": true'*|*'"ok":true'*) ;; *) echo "FAIL T8b: apply did not complete"; FAIL=1;; esac
[ "$RC8B" = "0" ] && [ "$T8B_MS" -lt 1000 ] || { echo "FAIL T8b: the rename waited on the key (${T8B_MS}ms) — the WHEN clause is not in effect"; FAIL=1; }

echo "== T8c: direct category BRANCH MOVE during a full apply takes both keys in canonical order, waits, lands after"
CATM=$(psql -d "$DB" -tAq -c "select id from room_categories where organization_id = '$ORG' and branch_id = '$BRANCH' and archived_at is null and id <> '$CAT' order by id limit 1;")
psql -d "$DB" -q -c "update season_rules set price_halalas = 21500 where id = '$BIGSEASON';"
DIG8C=$(psql -d "$DB" -tAq -c "$LOGIN select fn_season_preview(jsonb_build_object('season_id', '$BIGSEASON'))->>'digest';")
psql -d "$DB" -tAq -c "$LOGIN select fn_season_apply(jsonb_build_object('season_id', '$BIGSEASON', 'expected_digest', '$DIG8C', 'overwrite', true))::text;" > "$T/t8c-apply.out" 2>&1 &
APPLY_PID=$!
wait_apply_active
sleep 0.3
S=$(now)
psql -d "$DB" -q -c "update room_categories set branch_id = '$BRANCHB' where id = '$CATM';" > "$T/t8c-move.out" 2>&1 &
MOVE_PID=$!
T8C_BLOCKED=0
for i in $(seq 1 60); do
  psql -d "$DB" -tAq -c "select 1 from pg_locks where locktype = 'advisory' and not granted limit 1;" 2>/dev/null | grep -q 1 && { T8C_BLOCKED=1; break; }
  kill -0 "$MOVE_PID" 2>/dev/null || break
  sleep 0.05
done
wait "$MOVE_PID"; RC8C=$?; E=$(now)
T8C_MS=$(( (E - S) / 1000000 ))
wait "$APPLY_PID"
OUT_T8C=$(grep -v '^$' "$T/t8c-apply.out" | tail -1)
T8C_BR=$(psql -d "$DB" -tAq -c "select (branch_id = '$BRANCHB')::text from room_categories where id = '$CATM';")
echo "-- apply said: $OUT_T8C; branch move: exit $RC8C after ~${T8C_MS}ms; ungranted advisory lock observed while blocked: $T8C_BLOCKED (must be 1); moved to branch B: $T8C_BR (must be true, after the apply)"
case "$OUT_T8C" in *'"ok": true'*|*'"ok":true'*) ;; *) echo "FAIL T8c: apply did not complete"; FAIL=1;; esac
[ "$RC8C" = "0" ] && [ "$T8C_BR" = "true" ] || { echo "FAIL T8c: the branch move did not land"; FAIL=1; }
[ "$T8C_BLOCKED" = "1" ] || { echo "FAIL T8c: no advisory-key wait observed for the branch move (${T8C_MS}ms) — it did not queue on the keys"; FAIL=1; }
[ "$T8C_MS" -gt 1000 ] || { echo "FAIL T8c: the branch move barely waited (${T8C_MS}ms)"; FAIL=1; }

echo "== T9a: bulk DELETE holding branch B's key WAITS for the running apply on branch A — both complete, no deadlock"
for n in 0 1 2 3; do
  psql -d "$DB" -q -c "$LOGIN select fn_rate_calendar_set(jsonb_build_object('branch_id', '$BRANCHB', 'cells', jsonb_build_array(jsonb_build_object('category_id', '$CATB', 'night', '$D1'::date + 700 + $n)), 'price_halalas', 30000, 'reason', 'حذف جماعي ب'))->>'changed';" > /dev/null
  psql -d "$DB" -q -c "$LOGIN select fn_rate_calendar_set(jsonb_build_object('branch_id', '$BRANCH', 'cells', jsonb_build_array(jsonb_build_object('category_id', '$CAT', 'night', '$D1'::date + 700 + $n)), 'price_halalas', 30000, 'reason', 'حذف جماعي أ'))->>'changed';" > /dev/null
done
psql -d "$DB" -q -c "update season_rules set price_halalas = 20500 where id = '$BIGSEASON';"
DIG9=$(psql -d "$DB" -tAq -c "$LOGIN select fn_season_preview(jsonb_build_object('season_id', '$BIGSEASON'))->>'digest';")
# causal probe (txn-internal, no clock): rows the apply writes at 20500 on $BRANCH. Baseline BEFORE the apply = negative control (must be 0).
T9_BASE=$(psql -d "$DB" -tAq -c "select count(*) from rate_calendar where branch_id = '$BRANCH' and price_halalas = 20500;")
( psql -d "$DB" -tAq -c "$LOGIN select fn_season_apply(jsonb_build_object('season_id', '$BIGSEASON', 'expected_digest', '$DIG9', 'overwrite', true))::text;" > "$T/t9-apply.out" 2>&1; date +%s%N > "$T/t9-apply.end" ) &
APPLY_PID=$!
wait_apply_active
S=$(now)
cat > "$T/t9-bulk.sql" <<SQL
\set ON_ERROR_STOP on
begin;
delete from rate_calendar where branch_id = '$BRANCHB' and night >= '$D1'::date + 700 and night < '$D1'::date + 704;
delete from rate_calendar where branch_id = '$BRANCH' and night >= '$D1'::date + 700 and night < '$D1'::date + 704;
select 'APPLY-VISIBLE-IN-BULK ' || count(*) from rate_calendar where branch_id = '$BRANCH' and price_halalas = 20500;
select 'BULK-REACHED-COMMIT';
commit;
select 'BULK-DONE';
SQL
( psql -d "$DB" -q -f "$T/t9-bulk.sql" > "$T/t9-bulk.out" 2>&1; date +%s%N > "$T/t9-bulk.end" ) &
BULK_PID=$!
# repeated wait sampling for the whole lifetime of the bulk (a single sample can miss on fast machines)
T9_SAMPLES=0
for i in $(seq 1 400); do
  kill -0 "$BULK_PID" 2>/dev/null || break
  psql -d "$DB" -tAq -c "select 1 from pg_locks where locktype = 'advisory' and not granted limit 1;" 2>/dev/null | grep -q 1 && T9_SAMPLES=$((T9_SAMPLES+1))
  sleep 0.02
done
wait "$BULK_PID"; RC9=$?; E=$(now)
T9_MS=$(( (E - S) / 1000000 ))
wait "$APPLY_PID"
# completion ORDER is the proof, not elapsed time: the apply must end no later than the bulk
[ -f "$T/t9-apply.end" ] && T9_APPLY_END=$(cat "$T/t9-apply.end") || T9_APPLY_END=$(now)
[ -f "$T/t9-bulk.end" ] && T9_BULK_END=$(cat "$T/t9-bulk.end") || T9_BULK_END=$T9_APPLY_END
OUT_T9=$(grep -v '^$' "$T/t9-apply.out" | tail -1)
T9_DLOCKS=$(cat "$T/t9-apply.out" "$T/t9-bulk.out" | grep -c 'deadlock detected' || true)
T9_DONE=$(grep -c '^ *BULK-DONE' "$T/t9-bulk.out" || true)
echo "-- apply said: $OUT_T9; bulk: exit $RC9 in ~${T9_MS}ms; wait samples with ungranted advisory: $T9_SAMPLES (must be >=2: the bulk really queued on the key); deadlocks anywhere: $T9_DLOCKS (must be 0); BULK-DONE: $T9_DONE; completion order: bulk.end - apply.end = $(( (T9_BULK_END - T9_APPLY_END) / 1000000 ))ms (must be >= 0: the bulk ended no earlier than the apply)"
case "$OUT_T9" in *'"ok": true'*|*'"ok":true'*) ;; *) echo "FAIL T9a: apply did not complete"; FAIL=1;; esac
[ "$T9_DLOCKS" = "0" ] || { echo "FAIL T9a: a deadlock appeared in an apply-first schedule"; FAIL=1; }
[ "$T9_SAMPLES" -ge 2 ] || { echo "FAIL T9a: repeated sampling never saw the bulk waiting on the key ($T9_SAMPLES samples) — it did not queue behind the apply"; FAIL=1; }
# 100ms tolerance: the two psql exits are separate processes released by the same commit; their end stamps are a coin flip at ms scale
T9_VIS=$(grep -o 'APPLY-VISIBLE-IN-BULK [0-9]*' "$T/t9-bulk.out" | awk '{print $2}')
echo "-- causal order: baseline before apply = $T9_BASE (control, must be 0); inside the bulk after its deletes got the key, apply's rows visible = ${T9_VIS:-none} (must be >0: the apply had COMMITTED before the bulk proceeded; an early key release would show 0)"
[ "$T9_BASE" = "0" ] && [ "${T9_VIS:-0}" -gt 0 ] || { echo "FAIL T9a: causal order broken or control invalid — the bulk proceeded before the apply committed"; FAIL=1; }
[ "$T9_DONE" = "1" ] || { echo "FAIL T9a: the bulk did not commit whole (done=$T9_DONE)"; FAIL=1; }

echo "== T9b: bulk-first (finance's audit-chain shape, standalone) — apply gets bounded season_busy, bulk whole, re-apply ok"
psql -d "$DB" -q -c "$LOGIN select fn_rate_calendar_set(jsonb_build_object('branch_id', '$BRANCH', 'cells', jsonb_build_array(jsonb_build_object('category_id', '$CAT', 'night', '$D1'::date + 710)), 'price_halalas', 30000, 'reason', 'حذف أول'))->>'changed';" > /dev/null
DIG9B=$(psql -d "$DB" -tAq -c "$LOGIN select fn_season_preview(jsonb_build_object('season_id', '$SMALLSEASON'))->>'digest';")
psql -d "$DB" -q > "$T/t9b-bulk.out" 2>&1 <<SQL &
\set ON_ERROR_STOP on
begin;
delete from rate_calendar where category_id = '$CAT' and night = '$D1'::date + 710;
select 'BULK-HELD';
select pg_sleep(2.5);
select 'BULK-REACHED-COMMIT';
commit;
select 'BULK-DONE';
SQL
PID9B=$!
for i in $(seq 1 100); do grep -q 'BULK-HELD' "$T/t9b-bulk.out" 2>/dev/null && break; sleep 0.05; done
sleep 0.2
S=$(now); OUT_T9B=$(psql -d "$DB" -tAq -c "$LOGIN select fn_season_apply(jsonb_build_object('season_id', '$SMALLSEASON', 'expected_digest', '$DIG9B', 'overwrite', true))::text;" 2>&1); E=$(now)
T9B_MS=$(( (E - S) / 1000000 ))
wait "$PID9B"
T9B_DONE=$(grep -c '^ *BULK-DONE' "$T/t9b-bulk.out" || true)
T9B_CELL=$(psql -d "$DB" -tAq -c "select coalesce((select price_halalas::text from rate_calendar where category_id = '$CAT' and night = '$D1'::date + 710), '-');")
echo "-- apply said after ~${T9B_MS}ms: $(echo "$OUT_T9B" | head -1); bulk BULK-DONE: $T9B_DONE; deleted cell still gone: $T9B_CELL (must be -)"
case "$OUT_T9B" in *"VALIDATION: season_busy"*) ;; *) echo "FAIL T9b: expected bounded season_busy against the bulk-held key"; FAIL=1;; esac
[ "$T9B_MS" -lt 3500 ] || { echo "FAIL T9b: unbounded wait (${T9B_MS}ms)"; FAIL=1; }
[ "$T9B_DONE" = "1" ] && [ "$T9B_CELL" = "-" ] || { echo "FAIL T9b: the bulk did not commit whole"; FAIL=1; }
psql -d "$DB" -q -c "update season_rules set price_halalas = 27500 where id = '$SMALLSEASON';"
DIG9C=$(psql -d "$DB" -tAq -c "$LOGIN select fn_season_preview(jsonb_build_object('season_id', '$SMALLSEASON'))->>'digest';")
OUT_T9C=$(psql -d "$DB" -tAq -c "$LOGIN select fn_season_apply(jsonb_build_object('season_id', '$SMALLSEASON', 'expected_digest', '$DIG9C', 'overwrite', true))::text;" 2>&1)
echo "-- after the bulk commits, the re-apply says: $(echo "$OUT_T9C" | head -1)"
case "$OUT_T9C" in *'"ok": true'*|*'"ok":true'*) ;; *) echo "FAIL T9b: the re-apply did not succeed once the bulk released"; FAIL=1;; esac

echo "== T10: pre-lock denials, individually proved while the branch key is DEMONSTRABLY HELD"
psql -d "$DB" -q > "$T/t10-holder.out" 2>&1 <<SQL &
begin;
select pg_advisory_xact_lock(hashtextextended('rate_write:' || '$BRANCH'::text, 9902));
select 'KEY-HELD';
select pg_sleep(5);
commit;
SQL
PID10=$!
for i in $(seq 1 100); do grep -q 'KEY-HELD' "$T/t10-holder.out" 2>/dev/null && break; sleep 0.05; done
sleep 0.1
S=$(now); OUT_T10A=$(psql -d "$DB" -tAq -c "$LOGIN_SUP select fn_season_apply(jsonb_build_object('season_id', '$SMALLSEASON', 'expected_digest', 'x'))::text;" 2>&1); E=$(now)
T10A_MS=$(( (E - S) / 1000000 ))
S=$(now); OUT_T10B=$(psql -d "$DB" -tAq -c "$LOGIN_OWN3 select fn_season_apply(jsonb_build_object('season_id', '$SMALLSEASON', 'expected_digest', 'x'))::text;" 2>&1); E=$(now)
T10B_MS=$(( (E - S) / 1000000 ))
S=$(now); OUT_T10C=$(psql -d "$DB" -tAq -c "$LOGIN select fn_season_apply(jsonb_build_object('season_id', '$SMALLSEASON', 'expected_digest', 'x'))::text;" 2>&1); E=$(now)
T10C_MS=$(( (E - S) / 1000000 ))
CATD=$(psql -d "$DB" -tAq -c "select id from room_categories where organization_id = '$ORG' and branch_id = '$BRANCH' and archived_at is null and id <> '$CAT' order by id limit 1;")
S=$(now); OUT_T10D=$(psql -d "$DB" -tAq -c "$LOGIN_SUP select fn_admin_archive_definition('room_category', '$CATD', 'سبب', true)::text;" 2>&1); E=$(now)
T10D_MS=$(( (E - S) / 1000000 ))
S=$(now); OUT_T10E=$(psql -d "$DB" -tAq -c "$LOGIN_OWN3 select fn_admin_archive_definition('room_category', '$CATD', 'سبب', true)::text;" 2>&1); E=$(now)
T10E_MS=$(( (E - S) / 1000000 ))
S=$(now); OUT_T10F=$(psql -d "$DB" -tAq -c "$LOGIN select fn_admin_archive_definition('room_category', '70000000-0000-0000-0000-00000000ffff', 'سبب', true)::text;" 2>&1); E=$(now)
T10F_MS=$(( (E - S) / 1000000 ))
wait "$PID10"
echo "-- apply: supervisor without rates grant: ${T10A_MS}ms :: $(echo "$OUT_T10A" | tail -1 | cut -c1-100) (must be FORBIDDEN, <1500ms)"
echo "-- apply: manager with membership on branch B only: ${T10B_MS}ms :: $(echo "$OUT_T10B" | tail -1 | cut -c1-100) (must be FORBIDDEN, <1500ms)"
echo "-- apply control (valid caller): ${T10C_MS}ms :: $(echo "$OUT_T10C" | tail -1 | cut -c1-100) (must be season_busy ~2s: the key was really held)"
echo "-- archive: supervisor without the definitions page-edit grant: ${T10D_MS}ms :: $(echo "$OUT_T10D" | tail -1 | cut -c1-100) (must be FORBIDDEN, <1500ms — the 0132 page gate runs first)"
echo "-- archive: foreign-branch manager: ${T10E_MS}ms :: $(echo "$OUT_T10E" | tail -1 | cut -c1-100) (must be FORBIDDEN, <1500ms — require_branch before the key)"
echo "-- archive: missing id: ${T10F_MS}ms :: $(echo "$OUT_T10F" | tail -1 | cut -c1-100) (must be NOT_FOUND, <1500ms — ordering preserved)"
case "$OUT_T10A" in *FORBIDDEN*) ;; *) echo "FAIL T10a: supervisor not refused FORBIDDEN"; FAIL=1;; esac
case "$OUT_T10B" in *FORBIDDEN*) ;; *) echo "FAIL T10b: foreign-branch owner not refused FORBIDDEN"; FAIL=1;; esac
[ "$T10A_MS" -lt 1500 ] && [ "$T10B_MS" -lt 1500 ] || { echo "FAIL T10: an apply denial reached the lock (a: ${T10A_MS}ms, b: ${T10B_MS}ms)"; FAIL=1; }
case "$OUT_T10C" in *"VALIDATION: season_busy"*) ;; *) echo "FAIL T10c: the control did not prove the held key"; FAIL=1;; esac
[ "$T10C_MS" -gt 1500 ] && [ "$T10C_MS" -lt 3500 ] || { echo "FAIL T10c: control timing off (${T10C_MS}ms)"; FAIL=1; }
case "$OUT_T10D" in *FORBIDDEN*) ;; *) echo "FAIL T10d: archive page gate did not refuse the supervisor first"; FAIL=1;; esac
case "$OUT_T10E" in *FORBIDDEN*) ;; *) echo "FAIL T10e: archive did not refuse the foreign-branch owner before the lock"; FAIL=1;; esac
case "$OUT_T10F" in *NOT_FOUND*) ;; *) echo "FAIL T10f: missing-id archive did not return NOT_FOUND"; FAIL=1;; esac
[ "$T10D_MS" -lt 1500 ] && [ "$T10E_MS" -lt 1500 ] && [ "$T10F_MS" -lt 1500 ] || { echo "FAIL T10: an archive denial/NOT_FOUND reached the lock (d: ${T10D_MS}ms, e: ${T10E_MS}ms, f: ${T10F_MS}ms)"; FAIL=1; }

echo "== T10g: concurrent unkeyed change between the scope read and the FOR UPDATE re-select is absorbed"
psql -d "$DB" -q > "$T/t10g-holder.out" 2>&1 <<SQL &
\set ON_ERROR_STOP on
begin;
update room_categories set name_ar = name_ar || ' متزامن' where id = '$CATD';
select 'ROW-HELD';
select pg_sleep(1.5);
commit;
SQL
PID10G=$!
for i in $(seq 1 100); do grep -q 'ROW-HELD' "$T/t10g-holder.out" 2>/dev/null && break; sleep 0.05; done
sleep 0.1
S=$(now); OUT_T10G=$(psql -d "$DB" -tAq -c "$LOGIN select fn_admin_archive_definition('room_category', '$CATD', 'سبب', true)::text;" 2>&1); E=$(now)
T10G_MS=$(( (E - S) / 1000000 ))
wait "$PID10G"
T10G_ARCH=$(psql -d "$DB" -tAq -c "select (archived_at is not null and name_ar like '%متزامن')::text from room_categories where id = '$CATD';")
echo "-- archive said after ~${T10G_MS}ms: $(echo "$OUT_T10G" | tail -1 | cut -c1-100) (must have waited >1000ms on the row lock, then completed); archived WITH the concurrent rename: $T10G_ARCH (must be true)"
case "$OUT_T10G" in *'"ok": true'*|*'"ok":true'*) ;; *) echo "FAIL T10g: the archive did not complete after the concurrent change"; FAIL=1;; esac
[ "$T10G_MS" -gt 1000 ] || { echo "FAIL T10g: the archive did not wait on the row lock (${T10G_MS}ms) — the FOR UPDATE re-select is not guarding the row"; FAIL=1; }
[ "$T10G_ARCH" = "true" ] || { echo "FAIL T10g: the archive did not land on the latest committed row"; FAIL=1; }

echo "== T10h: concurrent branch MOVE during fn_admin_archive_definition — atomic refusal, no write, no audit"
CATH=$(psql -d "$DB" -tAq -c "select id from room_categories where organization_id = '$ORG' and branch_id = '$BRANCH' and archived_at is null and id <> '$CAT' order by id limit 1;")
AUD_H0=$(psql -d "$DB" -tAq -c "select count(*) from audit_events where entity_id = '$CATH';")
psql -d "$DB" -q > "$T/t10h-mover.out" 2>&1 <<SQL &
\set ON_ERROR_STOP on
begin;
update room_categories set branch_id = '$BRANCHB' where id = '$CATH';
select 'MOVED';
select pg_sleep(1.5);
commit;
SQL
PIDH=$!
for i in $(seq 1 100); do grep -q 'MOVED' "$T/t10h-mover.out" 2>/dev/null && break; sleep 0.05; done
sleep 0.1
S=$(now); OUT_T10H=$(psql -d "$DB" -tAq -c "$LOGIN_OWN2 select fn_admin_archive_definition('room_category', '$CATH', 'سبب', true)::text;" 2>&1); E=$(now)
T10H_MS=$(( (E - S) / 1000000 ))
wait "$PIDH"
AUD_H1=$(psql -d "$DB" -tAq -c "select count(*) from audit_events where entity_id = '$CATH';")
H_ARCH=$(psql -d "$DB" -tAq -c "select (archived_at is null)::text from room_categories where id = '$CATH';")
H_MOVED=$(psql -d "$DB" -tAq -c "select (branch_id = '$BRANCHB')::text from room_categories where id = '$CATH';")
echo "-- archive caller (old branch only) said after ~${T10H_MS}ms: $(echo "$OUT_T10H" | tail -1 | cut -c1-110) (must be VERSION_CONFLICT; waited >1000ms on the mover's keys)"
echo "-- no write (archived_at still null): $H_ARCH; no audit rows added: $AUD_H0 -> $AUD_H1; the mover's move landed: $H_MOVED"
case "$OUT_T10H" in *VERSION_CONFLICT*) ;; *) echo "FAIL T10h: expected VERSION_CONFLICT after the concurrent move"; FAIL=1;; esac
[ "$T10H_MS" -gt 1000 ] && [ "$T10H_MS" -lt 6000 ] || { echo "FAIL T10h: timing off (${T10H_MS}ms) — did the caller queue behind the mover's keys?"; FAIL=1; }
[ "$H_ARCH" = "true" ] || { echo "FAIL T10h: the refused archive wrote"; FAIL=1; }
[ "$AUD_H1" = "$AUD_H0" ] || { echo "FAIL T10h: the refused archive wrote an audit row"; FAIL=1; }
[ "$H_MOVED" = "true" ] || { echo "FAIL T10h: the mover did not land — the test is vacuous"; FAIL=1; }

echo "== T10i: concurrent branch MOVE during fn_admin_upsert_room_category — atomic refusal, no write, no audit"
CATI=$(psql -d "$DB" -tAq -c "select id from room_categories where organization_id = '$ORG' and branch_id = '$BRANCH' and archived_at is null and id <> '$CAT' order by id limit 1;")
NAME_I0=$(psql -d "$DB" -tAq -c "select name_ar from room_categories where id = '$CATI';")
AUD_I0=$(psql -d "$DB" -tAq -c "select count(*) from audit_events where entity_id = '$CATI';")
psql -d "$DB" -q > "$T/t10i-mover.out" 2>&1 <<SQL &
\set ON_ERROR_STOP on
begin;
update room_categories set branch_id = '$BRANCHB' where id = '$CATI';
select 'MOVED';
select pg_sleep(1.5);
commit;
SQL
PIDI=$!
for i in $(seq 1 100); do grep -q 'MOVED' "$T/t10i-mover.out" 2>/dev/null && break; sleep 0.05; done
sleep 0.1
S=$(now); OUT_T10I=$(psql -d "$DB" -tAq -c "$LOGIN_OWN2 select fn_admin_upsert_room_category(jsonb_build_object('id', '$CATI', 'name_ar', 'محاولة سباق', 'version', 1))::text;" 2>&1); E=$(now)
T10I_MS=$(( (E - S) / 1000000 ))
wait "$PIDI"
AUD_I1=$(psql -d "$DB" -tAq -c "select count(*) from audit_events where entity_id = '$CATI';")
NAME_I1=$(psql -d "$DB" -tAq -c "select name_ar from room_categories where id = '$CATI';")
I_MOVED=$(psql -d "$DB" -tAq -c "select (branch_id = '$BRANCHB')::text from room_categories where id = '$CATI';")
echo "-- upsert caller (old branch only) said after ~${T10I_MS}ms: $(echo "$OUT_T10I" | tail -1 | cut -c1-110) (must be VERSION_CONFLICT; waited >1000ms)"
echo "-- no write (name unchanged): $([ "$NAME_I1" = "$NAME_I0" ] && echo true || echo FALSE); no audit rows added: $AUD_I0 -> $AUD_I1; the mover's move landed: $I_MOVED"
case "$OUT_T10I" in *VERSION_CONFLICT*) ;; *) echo "FAIL T10i: expected VERSION_CONFLICT after the concurrent move"; FAIL=1;; esac
[ "$T10I_MS" -gt 1000 ] && [ "$T10I_MS" -lt 6000 ] || { echo "FAIL T10i: timing off (${T10I_MS}ms)"; FAIL=1; }
[ "$NAME_I1" = "$NAME_I0" ] || { echo "FAIL T10i: the refused upsert wrote"; FAIL=1; }
[ "$AUD_I1" = "$AUD_I0" ] || { echo "FAIL T10i: the refused upsert wrote an audit row"; FAIL=1; }
[ "$I_MOVED" = "true" ] || { echo "FAIL T10i: the mover did not land — the test is vacuous"; FAIL=1; }

psql -d "$DB" -v ON_ERROR_STOP=1 -q <<SQL
delete from season_rules where organization_id = '$ORG';
delete from rate_calendar where organization_id = '$ORG';
delete from rate_restrictions where organization_id = '$ORG';
delete from room_categories where organization_id = '$ORG';
delete from branch_memberships where staff_id in ('$OWNER', '$SUP', '$OWNER3', '$OWNER2');
-- org/branch/staff shells stay (fn_guard_last_owner; throwaway DB)
SQL
echo "-- outputs kept in $T"
if [ "$FAIL" = "0" ]; then echo "COMPOSED RACE: all schedules behaved (executor still inspects the outputs above)"; else echo "COMPOSED RACE: FAILURES above"; exit 1; fi
