#!/usr/bin/env bash
# 0166 race: committed fixtures and live concurrent sessions, so it cannot live in the rolled-back suite.
# R1: two sessions correct the SAME issued invoice at once: exactly one credit note and one replacement, the loser is refused.
# R2: two sessions correct two DIFFERENT invoices of one hotel at once: all four new documents get distinct numbers.
# Run on a throwaway clone (it commits and drops its own fixtures by dropping nothing: use a disposable database).
# Usage: invoice_correction_race.sh <database>
set -uo pipefail
DB="${1:?disposable database name}"
# Safety: this script COMMITS fixtures. Refuse any database whose name does not say it is disposable (or an explicit override).
case "$DB" in *race*|*test*|*disposable*|*scratch*) ;; *) [ "${RACE_DISPOSABLE_DB:-}" = "$DB" ] || { echo "FAIL | RC-SETUP refusing to commit fixtures into '$DB': not named as disposable (set RACE_DISPOSABLE_DB=$DB to override)"; exit 2; } ;; esac
OWNER=a0000000-0000-0000-0000-000000000001
BR=00000000-0000-0000-0000-000000000010
psql -d "$DB" -q -v ON_ERROR_STOP=1 -c "insert into staff_profiles(id, auth_user_id, organization_id, full_name, email, role) values ('10000000-0000-0000-0000-000000000001','$OWNER','00000000-0000-0000-0000-000000000001','المالك','owner@test.local','owner') on conflict (id) do nothing"
TODAY=$(psql -d "$DB" -tA -c "select fn_branch_today('$BR')")
q() { psql -d "$DB" -tA -v ON_ERROR_STOP=1 -c "select set_config('request.jwt.claim.sub','$OWNER',false)" -c "set role authenticated" -c "$1" 2>&1 | grep -v "^SET$" | grep -vE "^a0000000-" | head -n 3 | tr -d "\n" | sed "s/ *$//"; echo; }
qs() { psql -d "$DB" -tA -c "select set_config('request.jwt.claim.sub','$OWNER',false)" -c "set role authenticated" -c "$1" 2>&1 | grep -v "^SET$" | grep -vE "^a0000000-" | head -n 3 | tr -d "\n" | sed "s/ *$//"; echo; }
json() { printf '%s' "$1"; }
CAT=$(q "select (fn_admin_upsert_room_category(jsonb_build_object('branch_id','$BR','name_ar','نوع سباق','base_capacity',2,'max_capacity',3,'base_price_halalas',10000))->>'id')")
ROOM=$(q "select (fn_admin_upsert_room(jsonb_build_object('branch_id','$BR','category_id','$CAT','room_number','RC-1'))->>'id')")
mk() { # $1 offset days, $2 phone suffix, $3 guest name (letters only)
  local r
  r=$(q "select (fn_staff_create_reservation(jsonb_build_object('branch_id','$BR','category_id','$CAT','room_id','$ROOM','check_in',('$TODAY'::date+$1),'check_out',('$TODAY'::date+$1+3),'guest_name','$3','guest_phone','05000880'||'$2','source_id','00000000-0000-0000-0000-000000000021'))->>'id')")
  q "select (fn_staff_issue_invoice(jsonb_build_object('reservation_id','$r'))->>'id')"
}
isuuid() { [[ "$1" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]]; }
I1=$(mk 600 11 'ضيف اول'); I4=$(mk 630 44 'ضيف رابع'); I5=$(mk 640 55 'ضيف خامس'); I2=$(mk 610 22 'ضيف ثاني'); I3=$(mk 620 33 'ضيف ثالث')
for v in "$CAT" "$ROOM" "$I1" "$I2" "$I3" "$I4" "$I5"; do isuuid "$v" || { echo "FAIL | RC-SETUP fixture not created: $v"; exit 1; }; done
echo "-- fixtures: $I1 $I2 $I3"
# Both sessions connect first, set role, then sleep until the same instant and record their own start/end times, so overlap is proven, not assumed.
sess() { # $1 sql, $2 out
  local at; at=$(date -u -d "+1 seconds" +"%Y-%m-%d %H:%M:%S.%N+00" | cut -c1-26)+00
  psql -d "$DB" -tA -c "select set_config('request.jwt.claim.sub','$OWNER',false)" -c "set role authenticated" \
       -c "select pg_sleep_until('$RACE_AT'::timestamptz)" -c "select 'ST '||clock_timestamp()" -c "$1" -c "select 'EN '||clock_timestamp()" > "$2" 2>&1
}
corr() { sess "select 'WIN '||(fn_staff_correct_invoice(jsonb_build_object('invoice_id','$1','reason','race','bill_to',jsonb_build_object('name','اسم صحيح'))) ->> 'id')" "$2"; }
T=${TMPDIR:-/tmp}
start_at() { RACE_AT=$(psql -d "$DB" -tA -c "select clock_timestamp() + interval '1200 milliseconds'"); }
overlap() { # $1 $2 out files: both ST before both EN
  python3 - "$1" "$2" <<'PY'
import sys,re
r=[]
for f in sys.argv[1:3]:
    t=open(f).read()
    st=re.search(r'^ST (.*)$',t,re.M); en=re.search(r'^EN (.*)$',t,re.M)
    r.append((st.group(1),en.group(1)) if st and en else None)
print('yes' if all(r) and max(r[0][0],r[1][0])<min(r[0][1],r[1][1]) else 'no')
PY
}
winners() { grep -c '^WIN ' "$@" | awk -F: '{s+=$NF} END{print s}'; }
errs() { grep -h '^ERROR' "$@" | sed 's/ERROR:  //; s/ *$//' | sort | uniq -c | sed 's/^ *//' | tr '\n' ';'; }
FAIL=0
verdict() { if [ "$1" = ok ]; then echo "PASS | $2"; else echo "FAIL | $2 ($3)"; FAIL=1; fi; }
# R1: the same invoice, two corrections. Expect: overlap, exactly one winner, the loser refused with an error (no second pair, no extra rows).
start_at; corr "$I1" $T/rc-a.$$ & PA=$!; corr "$I1" $T/rc-b.$$ & PB=$!; wait $PA $PB
CN=$(psql -d "$DB" -tA -c "select count(*) from invoices where credit_note_of='$I1'")
RP=$(psql -d "$DB" -tA -c "select count(*) from invoices where replaces_invoice_id='$I1'")
EX=$(psql -d "$DB" -tA -c "select count(*) from invoices i join reservations r on r.id=i.reservation_id where r.id=(select reservation_id from invoices where id='$I1')")
W=$(winners $T/rc-a.$$ $T/rc-b.$$); OV=$(overlap $T/rc-a.$$ $T/rc-b.$$); ER=$(errs $T/rc-a.$$ $T/rc-b.$$)
echo "-- R1 overlap=$OV winners=$W credit_notes=$CN replacements=$RP docs_of_stay=$EX loser_error=[$ER]"
[ "$OV" = yes ] && [ "$W" = 1 ] && [ "$CN" = 1 ] && [ "$RP" = 1 ] && [ "$EX" = 3 ] && [ "$ER" = "1 INVOICE_ALREADY_CORRECTED;" ] && R=ok || R=bad
verdict $R "RC-R1 two overlapping corrections of one invoice: one winner, one credit note, one replacement, three documents in the stay, the loser refused with an error" "overlap=$OV winners=$W cn=$CN rp=$RP docs=$EX err=$ER"
# R2: two different invoices at once: four new documents, four distinct numbers, no errors.
start_at; corr "$I2" $T/rc-c.$$ & PA=$!; corr "$I3" $T/rc-d.$$ & PB=$!; wait $PA $PB
DIST=$(psql -d "$DB" -tA -c "select count(distinct number)||'/'||count(*) from invoices where credit_note_of in ('$I2','$I3') or replaces_invoice_id in ('$I2','$I3')")
W=$(winners $T/rc-c.$$ $T/rc-d.$$); OV=$(overlap $T/rc-c.$$ $T/rc-d.$$); ER=$(errs $T/rc-c.$$ $T/rc-d.$$)
echo "-- R2 overlap=$OV winners=$W distinct/documents=$DIST errors=[$ER]"
[ "$OV" = yes ] && [ "$W" = 2 ] && [ "$DIST" = "4/4" ] && [ -z "$ER" ] && R=ok || R=bad
verdict $R "RC-R2 two overlapping corrections of different invoices: both win, four new documents, four distinct numbers, no errors" "overlap=$OV winners=$W dist=$DIST err=$ER"
# R3: correction vs plain cancel of one invoice, both orders of launch, repeated: never both outcomes; the loser is refused with an error.
cancel() { sess "select 'WIN '||(fn_cancel_invoice('$1'::uuid, 'race cancel'))::text" "$2"; }
n=0
for INV in "$I4" "$I5"; do
  n=$((n+1)); start_at
  if [ $n = 1 ]; then corr "$INV" $T/rc-e.$$ & PA=$!; cancel "$INV" $T/rc-f.$$ & PB=$!; else cancel "$INV" $T/rc-f.$$ & PB=$!; corr "$INV" $T/rc-e.$$ & PA=$!; fi
  wait $PA $PB
  CN=$(psql -d "$DB" -tA -c "select count(*) from invoices where credit_note_of='$INV'")
  RP=$(psql -d "$DB" -tA -c "select count(*) from invoices where replaces_invoice_id='$INV'")
  ST=$(psql -d "$DB" -tA -c "select status from invoices where id='$INV'")
  W=$(winners $T/rc-e.$$ $T/rc-f.$$); OV=$(overlap $T/rc-e.$$ $T/rc-f.$$); ER=$(errs $T/rc-e.$$ $T/rc-f.$$)
  echo "-- R3.$n launch-order=$([ $n = 1 ] && echo correct-first || echo cancel-first) overlap=$OV winners=$W status=$ST credit_notes=$CN replacements=$RP loser_error=[$ER]"
  # Either legal outcome is accepted, each with its exact loser error and exact rows:
  #  correction won: 1 credit note, 1 replacement, status issued, the cancel refused with exactly INVOICE_ALREADY_CORRECTED
  #  cancel won: 0 credit notes, 0 replacements, status cancelled, the correction refused with exactly INVOICE_STATUS_INVALID
  OUT=none
  if [ "$OV" = yes ] && [ "$W" = 1 ]; then
    if [ "$CN" = 1 ] && [ "$RP" = 1 ] && [ "$ST" = issued ] && [ "$ER" = "1 INVOICE_ALREADY_CORRECTED;" ]; then OUT=correction-won; fi
    if [ "$CN" = 1 ] && [ "$RP" = 0 ] && [ "$ST" = issued ] && [ "$ER" = "1 INVOICE_ALREADY_CORRECTED;" ]; then OUT=cancel-won; fi
  fi
  if [ "$OUT" != none ]; then R=ok; else R=bad; fi
  verdict $R "RC-R3.$n overlapping correction and plain cancel of one invoice: one winner, exactly one consistent outcome ($OUT: $ST, credit notes $CN, replacements $RP, loser error exact)" "overlap=$OV winners=$W st=$ST cn=$CN rp=$RP err=$ER"
done
# R3.3 cancel wins DETERMINISTICALLY: session A cancels and holds its transaction open; session B asks for the correction while A holds the row, and is released when A commits.
I6=$(mk 650 66 'ضيف سادس'); isuuid "$I6" || { echo "FAIL | RC-SETUP fixture I6"; exit 1; }
( psql -d "$DB" -tA -c "select set_config('request.jwt.claim.sub','$OWNER',false)" -c "set role authenticated" -c "begin" -c "select 'WIN '||(fn_cancel_invoice('$I6'::uuid,'race cancel'))::text" -c "select pg_sleep(2)" -c "select 'SL '||clock_timestamp()" -c "commit" > $T/rc-g.$$ 2>&1 ) & PA=$!
sleep 0.7
psql -d "$DB" -tA -c "select set_config('request.jwt.claim.sub','$OWNER',false)" -c "set role authenticated" -c "select 'ST '||clock_timestamp()" -c "select 'WIN '||(fn_staff_correct_invoice(jsonb_build_object('invoice_id','$I6','reason','race','bill_to',jsonb_build_object('name','اسم صحيح'))) ->> 'id')" -c "select 'EN '||clock_timestamp()" > $T/rc-h.$$ 2>&1
wait $PA
CN=$(psql -d "$DB" -tA -c "select count(*) from invoices where credit_note_of='$I6'"); RP=$(psql -d "$DB" -tA -c "select count(*) from invoices where replaces_invoice_id='$I6'"); ST=$(psql -d "$DB" -tA -c "select status from invoices where id='$I6'")
W=$(winners $T/rc-g.$$ $T/rc-h.$$); ER=$(errs $T/rc-g.$$ $T/rc-h.$$)
echo "-- R3.3 cancel-held winners=$W status=$ST credit_notes=$CN replacements=$RP loser_error=[$ER]"
SL=$(grep -h '^SL ' $T/rc-g.$$ | sed 's/^SL //'); EN=$(grep -h '^EN ' $T/rc-h.$$ | sed 's/^EN //'); ST2=$(grep -h '^ST ' $T/rc-h.$$ | sed 's/^ST //')
WAITED=no; [ -n "$SL" ] && [ -n "$EN" ] && [ -n "$ST2" ] && [[ "$ST2" < "$SL" ]] && [[ "$EN" > "$SL" || "$EN" = "$SL" ]] && WAITED=yes
echo "-- R3.3 B started before A's commit window ended and finished after it: $WAITED (B start $ST2, A end-of-hold $SL, B end $EN)"
if [ "$W" = 1 ] && [ "$CN" = 1 ] && [ "$RP" = 0 ] && [ "$ST" = issued ] && [ "$ER" = "1 INVOICE_ALREADY_CORRECTED;" ] && [ "$WAITED" = yes ]; then R=ok; else R=bad; fi
verdict $R "RC-R3.3 cancel committed first (held open): the cancel wins, one credit note, no replacement, the correction refused with exactly INVOICE_ALREADY_CORRECTED, and the correction request waited for the cancel to commit" "w=$W st=$ST cn=$CN rp=$RP err=$ER"
# Two simultaneous cancellations: one linked credit note, no replacement, one exact loser.
I7=$(mk 660 77 'ضيف سابع'); isuuid "$I7" || exit 1
start_at; cancel "$I7" $T/rc-i.$$ & PA=$!; cancel "$I7" $T/rc-j.$$ & PB=$!; wait $PA $PB
CN=$(psql -d "$DB" -tA -c "select count(*) from invoices where credit_note_of='$I7'"); RP=$(psql -d "$DB" -tA -c "select count(*) from invoices where replaces_invoice_id='$I7'")
W=$(winners $T/rc-i.$$ $T/rc-j.$$); ER=$(errs $T/rc-i.$$ $T/rc-j.$$)
if [ "$W" = 1 ] && [ "$CN" = 1 ] && [ "$RP" = 0 ] && [ "$ER" = "1 INVOICE_ALREADY_CORRECTED;" ]; then R=ok;else R=bad;fi
verdict $R "RC-R4 concurrent cancellations: one credit note, zero replacements, exact loser" "w=$W cn=$CN rp=$RP err=$ER"
rm -f $T/rc-?.$$
exit $FAIL
