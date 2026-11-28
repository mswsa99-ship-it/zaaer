-- =====================================================================
-- Stay restrictions (0158 candidate): min stay, closed to arrival, stop sell; override (owner/manager, user yes 20:02:32);
-- external-confirmed recording (user yes 20:04:04, staff-attested). NOT RUN by the author: no PostgreSQL server was available.
-- Runs after core_tests.sql / rates_tests.sql on the same database (synthetic organisation, branch 010, staff 01 owner, 02 supervisor, 08 manager).
-- Every negative asserts the exception text AND that nothing was written (reservations, nights, audit rows, review items).
-- =====================================================================
\set ON_ERROR_STOP off
create temp table test_results(name text, ok boolean, detail text);
create or replace function t_today(p uuid) returns date language sql security definer as $$ select fn_branch_today(p) $$;
grant all on test_results to public;
create temp table ids(k text primary key, v uuid);
grant all on ids to public;
create temp sequence t_seq; grant all on sequence t_seq to public;
create or replace function t_login(p_uid uuid, p_email text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', p_uid::text, false);
  perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'email', p_email)::text, false);
end $$;
create or replace function t_record(p_name text, p_ok boolean, p_detail text default null) returns void language sql security definer as $$
  insert into test_results values (p_name, p_ok, p_detail);
$$;
create or replace function t_id(p_k text) returns uuid language sql security definer as $$ select v from ids where k = p_k $$;
create or replace function t_res(p uuid) returns reservations language sql security definer as $$ select * from reservations where id = p $$;
create or replace function t_count(p_sql text) returns bigint language plpgsql security definer as $$ declare n bigint; begin execute p_sql into n; return n; end $$;
create or replace function t_fails(p_sql text, p_like text) returns text language plpgsql as $$
begin
  execute p_sql;
  return 'accepted';
exception when others then
  return case when sqlerrm like p_like then 'ok' else sqlerrm end;
end $$;
create or replace function t_snap() returns text language sql security definer as $$
  select (select count(*) from reservations)::text || '/' || (select count(*) from reservation_nights)::text || '/' || (select count(*) from t_audit_all())::text
         || '/' || (select count(*) from review_items)::text
$$;
create or replace function t_state(p_res uuid) returns text language sql security definer as $$
  select md5(coalesce((select to_jsonb(r)::text from reservations r where r.id = p_res), '')
    || coalesce((select string_agg(to_jsonb(a)::text, '|' order by a.id) from reservation_allocations a where a.reservation_id = p_res), '')
    || coalesce((select string_agg(to_jsonb(n)::text, '|' order by n.id) from reservation_nights n where n.reservation_id = p_res), '')
    || coalesce((select string_agg(to_jsonb(c)::text, '|' order by c.id) from reservation_charges c where c.reservation_id = p_res), ''))
  || '/' || (select count(*) from t_audit_all())::text || '/' || (select count(*) from review_items)::text
$$;
create or replace function t_rev(p_res uuid) returns jsonb language sql security definer as $$ select details from review_items where reservation_id = p_res and kind = 'stay_restriction_conflict' limit 1 $$;
create or replace function t_audits(p_action text) returns bigint language sql security definer as $$ select count(*) from t_audit_all() where action = p_action $$;
create or replace function t_check(p_cat uuid, p_ci date, p_co date) returns jsonb language sql security definer as $$
  select fn_check_stay_restrictions('00000000-0000-0000-0000-000000000010', p_cat, p_ci, p_co)
$$;
create or replace function t_rr_raw(p_cat uuid, p_night date, p_stop boolean) returns void language sql security definer as $$
  insert into rate_restrictions(organization_id, branch_id, category_id, night, stop_sell)
  select organization_id, branch_id, id, p_night, p_stop from room_categories where id = p_cat
$$;
create or replace function t_pay(p_cat uuid, p_ci date, p_co date, p_src text default '00000000-0000-0000-0000-000000000021', p_extra jsonb default '{}'::jsonb) returns jsonb language sql as $$
  select jsonb_build_object('branch_id', '00000000-0000-0000-0000-000000000010', 'category_id', p_cat, 'check_in', p_ci, 'check_out', p_co,
    'guest_phone', '055' || lpad(nextval('t_seq')::text, 7, '0'), 'guest_name', 'ضيف القيود', 'source_id', p_src) || p_extra
$$;
create or replace function t_ext(p_ref text) returns jsonb language sql as $$
  select jsonb_build_object('external_ref', p_ref, 'platform_collects', false, 'platform_booked_on', t_today('00000000-0000-0000-0000-000000000010'))
$$;
create or replace function t_rs(p jsonb) returns jsonb language sql as $$ select fn_rate_restrictions_set(p || '{"branch_id":"00000000-0000-0000-0000-000000000010"}'::jsonb) $$;
create or replace function t_cell(p_cat uuid, p_night date) returns jsonb language sql as $$ select jsonb_build_array(jsonb_build_object('category_id', p_cat, 'night', p_night)) $$;
-- an exception text expected AND nothing written
create or replace function t_blocked(p_sql text, p_like text) returns text language plpgsql as $$
declare a text := t_snap(); r text; b text;
begin r := t_fails(p_sql, p_like); b := t_snap(); return case when r = 'ok' and a = b then 'ok' when r <> 'ok' then r else 'WROTE ' || a || ' -> ' || b end; end $$;
create or replace function t_create_blocked(p jsonb, p_like text) returns text language sql as $$ select t_blocked(format('select fn_staff_create_reservation(%L::jsonb)', p), p_like) $$;

-- ---------------------------------------------------------------- fixtures
create temp table days(k text primary key, v date); grant all on days to public;
insert into days values ('D', t_today('00000000-0000-0000-0000-000000000010') + 300);
create or replace function t_day(p_k text) returns date language sql security definer as $$ select v from days where k = p_k $$;
select t_login('a0000000-0000-0000-0000-000000000001', 'owner@test.local');
set role authenticated;
do $$ declare r jsonb; begin
  r := fn_admin_upsert_room_category(jsonb_build_object('branch_id', '00000000-0000-0000-0000-000000000010', 'name_ar', 'نوع القيود أ', 'base_capacity', 2, 'max_capacity', 3, 'base_price_halalas', 20000, 'min_nightly_halalas', 15000, 'price_mode', 'unified'));
  insert into ids values ('cat', (r->>'id')::uuid);
  r := fn_admin_upsert_room_category(jsonb_build_object('branch_id', '00000000-0000-0000-0000-000000000010', 'name_ar', 'نوع القيود ب', 'base_capacity', 2, 'max_capacity', 3, 'base_price_halalas', 20000, 'min_nightly_halalas', 15000, 'price_mode', 'unified'));
  insert into ids values ('cat2', (r->>'id')::uuid);
  r := fn_admin_upsert_room(jsonb_build_object('branch_id', '00000000-0000-0000-0000-000000000010', 'category_id', t_id('cat'), 'room_number', 'RR-A1')); insert into ids values ('roomA1', (r->>'id')::uuid);
  r := fn_admin_upsert_room(jsonb_build_object('branch_id', '00000000-0000-0000-0000-000000000010', 'category_id', t_id('cat'), 'room_number', 'RR-A2')); insert into ids values ('roomA2', (r->>'id')::uuid);
  r := fn_admin_upsert_room(jsonb_build_object('branch_id', '00000000-0000-0000-0000-000000000010', 'category_id', t_id('cat2'), 'room_number', 'RR-B1')); insert into ids values ('roomB1', (r->>'id')::uuid);
end $$;

-- RR01: set, read, quote keys
do $$ declare s1 jsonb; s2 jsonb; s3 jsonb; rd jsonb; q jsonb; qe jsonb; qd jsonb; qx jsonb; begin
  s1 := t_rs(jsonb_build_object('min_stay', 3, 'cells', t_cell(t_id('cat'), t_day('D') + 10)));
  s2 := t_rs(jsonb_build_object('closed_to_arrival', true, 'cells', t_cell(t_id('cat'), t_day('D') + 20)));
  s3 := t_rs(jsonb_build_object('stop_sell', true, 'cells', t_cell(t_id('cat'), t_day('D') + 30)));
  rd := fn_rate_restrictions('00000000-0000-0000-0000-000000000010', t_day('D') + 5, t_day('D') + 35);
  q := fn_quote_stay(jsonb_build_object('branch_id', '00000000-0000-0000-0000-000000000010', 'category_id', t_id('cat'), 'check_in', t_day('D') + 10, 'check_out', t_day('D') + 12, 'source_id', '00000000-0000-0000-0000-000000000021'));
  qe := fn_quote_stay(jsonb_build_object('branch_id', '00000000-0000-0000-0000-000000000010', 'category_id', t_id('cat'), 'check_in', t_day('D') + 40, 'check_out', t_day('D') + 42, 'source_id', '00000000-0000-0000-0000-000000000021'));
  qd := q; qx := fn_quote_stay(jsonb_build_object('branch_id', '00000000-0000-0000-0000-000000000010', 'category_id', t_id('cat'), 'check_in', t_day('D') + 10, 'check_out', t_day('D') + 12, 'source_id', '00000000-0000-0000-0000-000000000020', 'external_ref', 'X'));
  perform t_record('RR01 restrictions are set per type and night, read back, and shown in the quote without raising; old keys stay',
    (s1->>'changed')::int = 1 and (s2->>'changed')::int = 1 and (s3->>'changed')::int = 1 and jsonb_array_length(rd->'rows') = 3
    and q->'restrictions'->0->>'rule' = 'min_stay' and (q->'restrictions'->0->>'min_stay')::int = 3 and jsonb_array_length(qe->'restrictions') = 0
    and (q->>'can_override')::boolean and q->>'restriction_mode' = 'block' and qx->>'restriction_mode' = 'record_and_review'
    and q ? 'nights' and q ? 'total' and q ? 'rent_gross' and q ? 'discount_max', q::text || ' / ' || qx::text);
exception when others then perform t_record('RR01 restrictions are set per type and night, read back, and shown in the quote without raising; old keys stay', false, sqlerrm); end $$;

-- RR02: min stay boundary (n-1 fails, n passes)
do $$ declare a text; r jsonb; begin
  a := t_create_blocked(t_pay(t_id('cat'), t_day('D') + 10, t_day('D') + 12), 'VALIDATION: restriction_min_stay%');
  r := fn_staff_create_reservation(t_pay(t_id('cat'), t_day('D') + 10, t_day('D') + 13));
  perform t_record('RR02 minimum stay: one night short is refused with nothing written, the exact minimum passes', a = 'ok' and (r->>'ok')::boolean, a);
exception when others then perform t_record('RR02 minimum stay: one night short is refused with nothing written, the exact minimum passes', false, sqlerrm); end $$;

-- RR03: closed to arrival
do $$ declare a text; r1 jsonb; r2 jsonb; begin
  a := t_create_blocked(t_pay(t_id('cat'), t_day('D') + 20, t_day('D') + 22), 'VALIDATION: restriction_closed_arrival%');
  r1 := fn_staff_create_reservation(t_pay(t_id('cat'), t_day('D') + 18, t_day('D') + 20));   -- the closed night is the check-out day only
  r2 := fn_staff_create_reservation(t_pay(t_id('cat'), t_day('D') + 19, t_day('D') + 22));   -- the closed night is a middle night: arrival was the day before
  perform t_record('RR03 closed to arrival blocks the arrival night only; a closed check-out day or a closed middle night passes', a = 'ok' and (r1->>'ok')::boolean and (r2->>'ok')::boolean, a);
exception when others then perform t_record('RR03 closed to arrival blocks the arrival night only; a closed check-out day or a closed middle night passes', false, sqlerrm); end $$;

-- RR04: stop sell
do $$ declare a text; b text; c text; r jsonb; begin
  a := t_create_blocked(t_pay(t_id('cat'), t_day('D') + 29, t_day('D') + 32), 'VALIDATION: restriction_stop_sell%');   -- middle night
  b := t_create_blocked(t_pay(t_id('cat'), t_day('D') + 30, t_day('D') + 32), 'VALIDATION: restriction_stop_sell%');   -- first night
  c := t_create_blocked(t_pay(t_id('cat'), t_day('D') + 28, t_day('D') + 31), 'VALIDATION: restriction_stop_sell%');   -- last night
  r := fn_staff_create_reservation(t_pay(t_id('cat'), t_day('D') + 28, t_day('D') + 30));                               -- the stop-sell night is the check-out day only
  perform t_record('RR04 stop sell blocks any night of the stay (first, middle, last) and not the check-out day', a = 'ok' and b = 'ok' and c = 'ok' and (r->>'ok')::boolean, a || b || c);
exception when others then perform t_record('RR04 stop sell blocks any night of the stay (first, middle, last) and not the check-out day', false, sqlerrm); end $$;

-- RR05: multi-unit, the second unit violates: the first is not written
do $$ declare a text; begin
  perform t_rs(jsonb_build_object('stop_sell', true, 'cells', t_cell(t_id('cat2'), t_day('D') + 31)));
  a := t_create_blocked(t_pay(t_id('cat'), t_day('D') + 50, t_day('D') + 52, '00000000-0000-0000-0000-000000000021',
        jsonb_build_object('units', jsonb_build_array(jsonb_build_object('category_id', t_id('cat')), jsonb_build_object('category_id', t_id('cat2'), 'check_in', t_day('D') + 30, 'check_out', t_day('D') + 32)))),
        'VALIDATION: restriction_stop_sell%');
  perform t_record('RR05 a multi-unit booking whose second unit violates fails whole: no unit is written', a = 'ok', a);
exception when others then perform t_record('RR05 a multi-unit booking whose second unit violates fails whole: no unit is written', false, sqlerrm); end $$;

-- RR06: free stay (owner)
do $$ declare a text; begin
  a := t_blocked(format('select fn_staff_create_free_stay(%L::jsonb)', t_pay(t_id('cat'), t_day('D') + 29, t_day('D') + 31, '00000000-0000-0000-0000-000000000021', jsonb_build_object('reason', 'ضيافة'))),
                 'VALIDATION: restriction_stop_sell%');
  perform t_record('RR06 a free stay is refused on a stop-sell night like any booking (the free-stay reason is not an override reason)', a = 'ok', a);
exception when others then perform t_record('RR06 a free stay is refused on a stop-sell night like any booking (the free-stay reason is not an override reason)', false, sqlerrm); end $$;

-- RR07: amend
do $$ declare r jsonb; rid uuid; rid2 uuid; a text; s jsonb; ok1 jsonb; begin
  r := fn_staff_create_reservation(t_pay(t_id('cat'), t_day('D') + 60, t_day('D') + 62)); rid := (r->>'id')::uuid; insert into ids values ('resA', rid);
  perform t_rs(jsonb_build_object('stop_sell', true, 'cells', t_cell(t_id('cat'), t_day('D') + 62)));
  a := t_blocked(format('select fn_staff_amend_stay(%L, %L, %L, %L, %s)', rid, t_day('D') + 63, 'keep_rate', 'تمديد', (t_res(rid)).version), 'VALIDATION: restriction_stop_sell%');
  s := fn_staff_amend_stay(p_reservation => rid, p_new_check_out => t_day('D') + 61, p_pricing_mode => 'keep_rate', p_reason => 'تقصير', p_expected_version => (t_res(rid)).version);
  r := fn_staff_create_reservation(t_pay(t_id('cat'), t_day('D') + 70, t_day('D') + 72)); rid2 := (r->>'id')::uuid;
  ok1 := fn_staff_amend_stay(rid2, t_day('D') + 73, 'keep_rate', 'تمديد', (t_res(rid2)).version);
  perform t_record('RR07 an extension into a stop-sell night is refused unchanged; shortening and an unrestricted extension pass (named-argument call still works)',
    a = 'ok' and (s->>'ok')::boolean and (t_res(rid)).check_out = t_day('D') + 61 and (ok1->>'ok')::boolean and (t_res(rid2)).check_out = t_day('D') + 73, a);
exception when others then perform t_record('RR07 an extension into a stop-sell night is refused unchanged; shortening and an unrestricted extension pass (named-argument call still works)', false, sqlerrm); end $$;

-- RR08: switch room to another type
do $$ declare r jsonb; rid uuid; a text; sw jsonb; begin
  r := fn_staff_create_reservation(t_pay(t_id('cat'), t_day('D') + 80, t_day('D') + 83, '00000000-0000-0000-0000-000000000021', jsonb_build_object('room_id', t_id('roomA1')))); rid := (r->>'id')::uuid;
  perform t_rs(jsonb_build_object('stop_sell', true, 'cells', t_cell(t_id('cat2'), t_day('D') + 81)));
  a := t_blocked(format('select fn_staff_switch_room(%L, %L, null, %L, %s)', rid, t_id('roomB1'), 'تبديل', (t_res(rid)).version), 'VALIDATION: restriction_stop_sell%');
  perform t_rs(jsonb_build_object('stop_sell', false, 'cells', t_cell(t_id('cat2'), t_day('D') + 81)));
  sw := fn_staff_switch_room(p_reservation => rid, p_room => t_id('roomB1'), p_effective => null, p_reason => 'تبديل', p_expected_version => (t_res(rid)).version);
  perform t_record('RR08 a not-yet-arrived stay moved to another type is refused on a stop-sell night of that type, then passes once cleared (named call works)',
    a = 'ok' and (sw->>'ok')::boolean and (t_res(rid)).room_category_id = t_id('cat2'), a);
exception when others then perform t_record('RR08 a not-yet-arrived stay moved to another type is refused on a stop-sell night of that type, then passes once cleared (named call works)', false, sqlerrm); end $$;

-- RR09: admin negatives
do $$ declare a text[]; begin
  a := array[
    t_blocked(format('select t_rs(%L::jsonb)', jsonb_build_object('stop_sell', true, 'cells', t_cell(t_id('cat'), t_today('00000000-0000-0000-0000-000000000010') - 1))), 'VALIDATION: past_night%'),
    t_blocked(format('select t_rs(%L::jsonb)', jsonb_build_object('stop_sell', true, 'cells', t_cell(gen_random_uuid(), t_day('D') + 90))), 'BRANCH_MISMATCH%'),
    t_blocked(format('select t_rs(%L::jsonb)', jsonb_build_object('min_stay', 1, 'cells', t_cell(t_id('cat'), t_day('D') + 90))), 'VALIDATION: min_stay%'),
    t_blocked(format('select t_rs(%L::jsonb)', jsonb_build_object('cells', t_cell(t_id('cat'), t_day('D') + 90))), 'VALIDATION: restriction%'),
    t_blocked(format('select fn_rate_restrictions(%L, %L, %L)', '00000000-0000-0000-0000-000000000010', t_day('D'), t_day('D') + 200), 'VALIDATION: range%')];
  perform t_login('a0000000-0000-0000-0000-000000000002', 'sup@test.local');
  a := a || t_blocked(format('select t_rs(%L::jsonb)', jsonb_build_object('stop_sell', true, 'cells', t_cell(t_id('cat'), t_day('D') + 90))), 'FORBIDDEN%')
         || t_blocked(format('select fn_rate_restrictions(%L, %L, %L)', '00000000-0000-0000-0000-000000000010', t_day('D'), t_day('D') + 3), 'FORBIDDEN%');
  perform t_login('a0000000-0000-0000-0000-000000000001', 'owner@test.local');
  perform t_record('RR09 past night, a type of another branch, a minimum under 2, an empty change, an over-long range, and a role without rates are all refused with nothing written',
    a = array['ok','ok','ok','ok','ok','ok','ok'], array_to_string(a, ','));
exception when others then perform t_login('a0000000-0000-0000-0000-000000000001', 'owner@test.local'); perform t_record('RR09 past night, a type of another branch, a minimum under 2, an empty change, an over-long range, and a role without rates are all refused with nothing written', false, sqlerrm); end $$;

-- RR10: supervisor books what violates nothing, sees restrictions, cannot override
do $$ declare r jsonb; q jsonb; a text; b text; begin
  perform t_login('a0000000-0000-0000-0000-000000000002', 'sup@test.local');
  r := fn_staff_create_reservation(t_pay(t_id('cat'), t_day('D') + 120, t_day('D') + 122));
  q := fn_staff_quote('00000000-0000-0000-0000-000000000010', t_id('cat'), t_day('D') + 29, t_day('D') + 32);
  a := t_create_blocked(t_pay(t_id('cat'), t_day('D') + 29, t_day('D') + 32, '00000000-0000-0000-0000-000000000021', '{"restriction_override_reason":"سبب كاف"}'::jsonb), 'FORBIDDEN: restriction_override%');
  b := t_create_blocked(t_pay(t_id('cat'), t_day('D') + 130, t_day('D') + 132, '00000000-0000-0000-0000-000000000021', '{"restriction_override_reason":"سبب كاف"}'::jsonb), 'FORBIDDEN: restriction_override%');
  perform t_login('a0000000-0000-0000-0000-000000000001', 'owner@test.local');
  perform t_record('RR10 a supervisor books a stay that violates nothing and sees the restrictions in the quote; the override key from a supervisor is refused even on a clean stay',
    (r->>'ok')::boolean and jsonb_array_length(q->'restrictions') = 1 and not (q->>'can_override')::boolean and a = 'ok' and b = 'ok', q::text || a || b);
exception when others then perform t_login('a0000000-0000-0000-0000-000000000001', 'owner@test.local'); perform t_record('RR10 a supervisor books a stay that violates nothing and sees the restrictions in the quote; the override key from a supervisor is refused even on a clean stay', false, sqlerrm); end $$;

-- RR11: a rule added later never changes an existing reservation
do $$ declare rid uuid := t_id('resA'); n0 bigint; n1 bigint; ci date; begin
  n0 := t_count(format('select count(*) from reservation_nights where reservation_id = %L and status = %L', rid, 'active'));
  perform t_rs(jsonb_build_object('stop_sell', true, 'closed_to_arrival', true, 'min_stay', 5, 'cells', t_cell(t_id('cat'), t_day('D') + 60)));
  n1 := t_count(format('select count(*) from reservation_nights where reservation_id = %L and status = %L', rid, 'active'));
  perform t_record('RR11 a rule added after a booking leaves that reservation and its nights untouched', (t_res(rid)).check_in = t_day('D') + 60 and (t_res(rid)).status = 'confirmed' and n0 = n1 and n0 = 1, n0 || '/' || n1);
exception when others then perform t_record('RR11 a rule added after a booking leaves that reservation and its nights untouched', false, sqlerrm); end $$;

-- RR12: idempotent save, all defaults removes the row, one audit per change
do $$ declare a0 bigint; a1 bigint; a2 bigint; r1 jsonb; r2 jsonb; r3 jsonb; rows0 bigint; rows1 bigint; begin
  r1 := t_rs(jsonb_build_object('min_stay', 4, 'cells', t_cell(t_id('cat'), t_day('D') + 140)));
  a0 := t_audits('rates.restrictions_updated');
  r2 := t_rs(jsonb_build_object('min_stay', 4, 'cells', t_cell(t_id('cat'), t_day('D') + 140)));
  a1 := t_audits('rates.restrictions_updated');
  rows0 := t_count(format('select count(*) from rate_restrictions where category_id = %L and night = %L', t_id('cat'), t_day('D') + 140));
  r3 := t_rs(jsonb_build_object('clear_min_stay', true, 'cells', t_cell(t_id('cat'), t_day('D') + 140)));
  a2 := t_audits('rates.restrictions_updated');
  rows1 := t_count(format('select count(*) from rate_restrictions where category_id = %L and night = %L', t_id('cat'), t_day('D') + 140));
  perform t_record('RR12 saving identical values writes nothing and no audit; clearing the last restriction deletes the row and audits once',
    (r1->>'changed')::int = 1 and (r2->>'changed')::int = 0 and a1 = a0 and rows0 = 1 and (r3->>'changed')::int = 1 and a2 = a0 + 1 and rows1 = 0, a0 || '/' || a1 || '/' || a2);
exception when others then perform t_record('RR12 saving identical values writes nothing and no audit; clearing the last restriction deletes the row and audits once', false, sqlerrm); end $$;

-- RR13: override by owner or manager with a reason
do $$ declare r jsonb; a text[]; m1 text; m2 text; au0 bigint; au1 bigint; ov constant jsonb := '{"restriction_override_reason":"استثناء بموافقة الإدارة"}'::jsonb; n0 bigint; rid uuid; ex text; ro jsonb; begin
  perform t_login('a0000000-0000-0000-0000-000000000008', 'mgr@test.local');
  au0 := t_audits('reservation.restriction_override');
  -- manager with a reason, one stay per rule (nights from RR01; min stay 3 at D+10 needs a fresh free window: use the type's other nights)
  r := fn_staff_create_reservation(t_pay(t_id('cat'), t_day('D') + 20, t_day('D') + 22, '00000000-0000-0000-0000-000000000021', ov));   -- closed to arrival
  r := fn_staff_create_reservation(t_pay(t_id('cat'), t_day('D') + 29, t_day('D') + 32, '00000000-0000-0000-0000-000000000021', ov));   -- stop sell
  r := fn_staff_create_reservation(t_pay(t_id('cat'), t_day('D') + 10, t_day('D') + 12, '00000000-0000-0000-0000-000000000021', ov));   -- min stay (D+10..D+13 is taken by RR02 on one unit only; two units exist)
  au1 := t_audits('reservation.restriction_override');
  m1 := t_create_blocked(t_pay(t_id('cat'), t_day('D') + 29, t_day('D') + 32), 'VALIDATION: restriction_stop_sell%');
  m2 := t_create_blocked(t_pay(t_id('cat'), t_day('D') + 29, t_day('D') + 32, '00000000-0000-0000-0000-000000000021', '{"restriction_override_reason":"ab"}'::jsonb), 'VALIDATION: restriction_stop_sell%');
  -- the override does not lift availability
  perform t_login('a0000000-0000-0000-0000-000000000001', 'owner@test.local');
  perform fn_staff_create_reservation(t_pay(t_id('cat'), t_day('D') + 90, t_day('D') + 92, '00000000-0000-0000-0000-000000000021', jsonb_build_object('room_id', t_id('roomA1'))));
  perform t_rs(jsonb_build_object('stop_sell', true, 'cells', t_cell(t_id('cat'), t_day('D') + 91)));
  ex := t_blocked(format('select fn_staff_create_reservation(%L::jsonb)', t_pay(t_id('cat'), t_day('D') + 91, t_day('D') + 93, '00000000-0000-0000-0000-000000000021', ov || jsonb_build_object('room_id', t_id('roomA1')))), 'ROOM_NOT_AVAILABLE%');
  -- owner, multi-unit, one violating unit: both written, one audit row (only the violating unit has anything to override)
  n0 := t_audits('reservation.restriction_override');
  r := fn_staff_create_reservation(t_pay(t_id('cat'), t_day('D') + 29, t_day('D') + 32, '00000000-0000-0000-0000-000000000021', ov || jsonb_build_object('units', jsonb_build_array('{}'::jsonb, jsonb_build_object('category_id', t_id('cat2'), 'check_in', t_day('D') + 150, 'check_out', t_day('D') + 152)))));
  perform t_record('RR13 owner or manager with a reason of 3+ characters overrides each rule with one audit row; no reason, a 2-character reason, and an occupied unit are still refused',
    au1 = au0 + 3 and m1 = 'ok' and m2 = 'ok' and ex = 'ok' and (r->>'units')::int = 2 and t_audits('reservation.restriction_override') = n0 + 1,
    au0 || '/' || au1 || ' ' || m1 || m2 || ex);
exception when others then perform t_login('a0000000-0000-0000-0000-000000000001', 'owner@test.local'); perform t_record('RR13 owner or manager with a reason of 3+ characters overrides each rule with one audit row; no reason, a 2-character reason, and an occupied unit are still refused', false, sqlerrm); end $$;

-- RR14: amend override
do $$ declare rid uuid := t_id('resA'); a text; b text; c text; s jsonb; v int; begin
  -- resA now ends D+61; D+62 is a stop-sell night. Extension by one night goes through the override function only.
  perform t_login('a0000000-0000-0000-0000-000000000002', 'sup@test.local');
  v := (t_res(rid)).version;
  a := t_blocked(format('select fn_staff_amend_stay_override(%L::jsonb)', jsonb_build_object('reservation_id', rid, 'new_check_out', t_day('D') + 63, 'pricing_mode', 'keep_rate', 'reason', 'تمديد', 'expected_version', v, 'restriction_override_reason', 'سبب كاف')), 'FORBIDDEN: restriction_override%');
  perform t_login('a0000000-0000-0000-0000-000000000001', 'owner@test.local');
  b := t_blocked(format('select fn_staff_amend_stay_override(%L::jsonb)', jsonb_build_object('reservation_id', rid, 'new_check_out', t_day('D') + 63, 'pricing_mode', 'keep_rate', 'reason', 'تمديد', 'expected_version', v, 'restriction_override_reason', 'ab')), 'VALIDATION: restriction_stop_sell%');
  s := fn_staff_amend_stay_override(jsonb_build_object('reservation_id', rid, 'new_check_out', t_day('D') + 63, 'pricing_mode', 'keep_rate', 'reason', 'تمديد', 'expected_version', v, 'restriction_override_reason', 'استثناء بموافقة الإدارة'));
  perform t_record('RR14 only the owner or a manager extends into a stop-sell night, with a 3+ character reason; a supervisor is refused and the reservation stays unchanged',
    a = 'ok' and b = 'ok' and (s->>'ok')::boolean and (t_res(rid)).check_out = t_day('D') + 63 and t_audits('reservation.restriction_override') >= 1, a || b);
exception when others then perform t_login('a0000000-0000-0000-0000-000000000001', 'owner@test.local'); perform t_record('RR14 only the owner or a manager extends into a stop-sell night, with a 3+ character reason; a supervisor is refused and the reservation stays unchanged', false, sqlerrm); end $$;

-- RR15: external-confirmed booking (staff-attested): recorded with one review item and one audit row
do $$ declare r jsonb; rid uuid; n_rev0 bigint; n_rev1 bigint; au0 bigint; a text; b text; c text; d text; e text; r2 jsonb; n_rev2 bigint; ext_rev jsonb; begin
  n_rev0 := t_count('select count(*) from review_items where kind = ''stay_restriction_conflict''');
  au0 := t_audits('reservation.restriction_recorded');
  r := fn_staff_create_reservation(t_pay(t_id('cat'), t_day('D') + 29, t_day('D') + 32, '00000000-0000-0000-0000-000000000020', t_ext('EXT-RR-1')));
  rid := (r->>'id')::uuid;
  n_rev1 := t_count('select count(*) from review_items where kind = ''stay_restriction_conflict''');
  ext_rev := t_rev(rid);
  -- no violation: no review item, no audit
  r2 := fn_staff_create_reservation(t_pay(t_id('cat'), t_day('D') + 160, t_day('D') + 162, '00000000-0000-0000-0000-000000000020', t_ext('EXT-RR-2')));
  n_rev2 := t_count('select count(*) from review_items where kind = ''stay_restriction_conflict''');
  -- a direct source with the same violation is refused; the client keys that would switch it off are refused
  a := t_create_blocked(t_pay(t_id('cat'), t_day('D') + 29, t_day('D') + 32, '00000000-0000-0000-0000-000000000021', t_ext('EXT-RR-3')), 'VALIDATION: restriction_stop_sell%');
  b := t_create_blocked(t_pay(t_id('cat'), t_day('D') + 29, t_day('D') + 32, '00000000-0000-0000-0000-000000000021', '{"external_confirmed":true}'::jsonb), 'VALIDATION: restriction_key%');
  c := t_create_blocked(t_pay(t_id('cat'), t_day('D') + 29, t_day('D') + 32, '00000000-0000-0000-0000-000000000021', '{"skip_restrictions":true}'::jsonb), 'VALIDATION: restriction_key%');
  -- an external source without a platform number: not confirmed, refused (or refused earlier by the source rules)
  d := t_create_blocked(t_pay(t_id('cat'), t_day('D') + 29, t_day('D') + 32, '00000000-0000-0000-0000-000000000020', jsonb_build_object('platform_collects', false, 'platform_booked_on', t_today('00000000-0000-0000-0000-000000000010'))), 'VALIDATION: %');
  -- a repeated platform number: refused by the existing check
  e := t_create_blocked(t_pay(t_id('cat'), t_day('D') + 29, t_day('D') + 32, '00000000-0000-0000-0000-000000000020', t_ext('EXT-RR-1')), 'DUPLICATE_EXTERNAL_REF%');
  perform t_record('RR15 an external booking with a platform number that breaks a restriction is written with one review item and one audit row; no violation writes neither; a direct source, a client switch, a missing number and a repeated number are refused',
    (r->>'ok')::boolean and n_rev1 = n_rev0 + 1 and t_audits('reservation.restriction_recorded') = au0 + 1 and n_rev2 = n_rev1
    and a = 'ok' and b = 'ok' and c = 'ok' and d = 'ok' and e = 'ok' and ext_rev->'violations'->0->>'rule' = 'stop_sell' and ext_rev->>'external_ref' = 'EXT-RR-1',
    a || b || c || d || e || ' ' || coalesce(ext_rev::text, 'no review row'));
exception when others then perform t_record('RR15 an external booking with a platform number that breaks a restriction is written with one review item and one audit row; no violation writes neither; a direct source, a client switch, a missing number and a repeated number are refused', false, sqlerrm); end $$;

-- RR16: a supervisor records an external violating booking; an external extension is recorded too
do $$ declare r jsonb; rid uuid; s jsonb; n0 bigint; begin
  perform t_login('a0000000-0000-0000-0000-000000000002', 'sup@test.local');
  r := fn_staff_create_reservation(t_pay(t_id('cat'), t_day('D') + 29, t_day('D') + 32, '00000000-0000-0000-0000-000000000020', t_ext('EXT-RR-4')));
  rid := (fn_staff_create_reservation(t_pay(t_id('cat2'), t_day('D') + 170, t_day('D') + 172, '00000000-0000-0000-0000-000000000020', t_ext('EXT-RR-5')))->>'id')::uuid;
  perform t_login('a0000000-0000-0000-0000-000000000001', 'owner@test.local');
  perform t_rs(jsonb_build_object('stop_sell', true, 'cells', t_cell(t_id('cat2'), t_day('D') + 172)));
  n0 := t_audits('reservation.restriction_recorded');
  s := fn_staff_amend_stay(rid, t_day('D') + 173, 'keep_rate', 'تمديد', (t_res(rid)).version);
  perform t_record('RR16 a supervisor records an external booking that breaks a restriction; an external stay extended into a stop-sell night is recorded with an audit row, not refused',
    (r->>'ok')::boolean and (s->>'ok')::boolean and t_audits('reservation.restriction_recorded') = n0 + 1 and (t_res(rid)).check_out = t_day('D') + 173, s::text);
exception when others then perform t_login('a0000000-0000-0000-0000-000000000001', 'owner@test.local'); perform t_record('RR16 a supervisor records an external booking that breaks a restriction; an external stay extended into a stop-sell night is recorded with an audit row, not refused', false, sqlerrm); end $$;

-- RR17: past nights are never restricted; compatibility and ACLs
do $$ declare c jsonb; ov int; acl boolean[]; begin
  perform t_rr_raw(t_id('cat2'), t_today('00000000-0000-0000-0000-000000000010') - 3, true);
  c := t_check(t_id('cat2'), t_today('00000000-0000-0000-0000-000000000010') - 4, t_today('00000000-0000-0000-0000-000000000010') - 1);
  select count(*) into ov from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public'
    and p.proname in ('fn_staff_create_reservation', 'fn_staff_create_reservation_unit', 'fn_quote_stay', 'fn_staff_quote', 'fn_staff_amend_stay', 'fn_amend_stay_internal', 'fn_staff_switch_room', 'fn_rate_restrictions', 'fn_rate_restrictions_set', 'fn_check_stay_restrictions', 'fn_staff_amend_stay_override', 'fn_staff_switch_room_override');
  acl := array[
    has_function_privilege('authenticated', 'fn_check_stay_restrictions(uuid,uuid,date,date)', 'execute'),
    has_function_privilege('anon', 'fn_check_stay_restrictions(uuid,uuid,date,date)', 'execute'),
    has_function_privilege('authenticated', 'fn_enforce_stay_restrictions(uuid,uuid,date,date,text,text,text)', 'execute'),
    has_function_privilege('authenticated', 'fn_record_stay_restriction(uuid,uuid,jsonb,text,text,text,text)', 'execute'),
    has_function_privilege('authenticated', 'fn_amend_stay_core(uuid,date,text,text,boolean,text)', 'execute'),
    has_function_privilege('authenticated', 'fn_stay_restriction_mode(uuid,text,uuid)', 'execute'),
    has_function_privilege('authenticated', 'fn_restriction_external_mode()', 'execute'),
    has_function_privilege('authenticated', 'fn_stay_restrictions_raw(uuid,uuid,date,date)', 'execute'),
    has_function_privilege('authenticated', 'fn_extension_night_blocked(uuid)', 'execute'),
    has_function_privilege('authenticated', 'fn_staff_switch_room_core(uuid,uuid,date,text,integer,text)', 'execute'),
    has_function_privilege('anon', 'fn_staff_switch_room_override(jsonb)', 'execute'),
    has_function_privilege('anon', 'fn_rate_restrictions_set(jsonb)', 'execute'),
    has_function_privilege('anon', 'fn_rate_restrictions(uuid,date,date)', 'execute'),
    has_function_privilege('anon', 'fn_staff_amend_stay_override(jsonb)', 'execute'),
    has_table_privilege('authenticated', 'rate_restrictions', 'insert'), has_table_privilege('authenticated', 'rate_restrictions', 'update'), has_table_privilege('authenticated', 'rate_restrictions', 'delete'),
    not (select relrowsecurity from pg_class where oid = 'public.rate_restrictions'::regclass)];
  perform t_record('RR17 past nights are never restricted; one overload per function (old calls resolve); helpers are not callable by users; the table cannot be written or read by anon',
    c = '[]'::jsonb and ov = 12 and acl = array[false, false, false, false, false, false, false, false, false, false, false, false, false, false, false, false, false, false], c::text || ' ov=' || ov || ' ' || array_to_string(acl, ','));
exception when others then perform t_record('RR17 past nights are never restricted; one overload per function (old calls resolve); helpers are not callable by users; the table cannot be written or read by anon', false, sqlerrm); end $$;

-- RR19: the guest journey has NO staff identity: the internal amend path must still apply the rules (no FORBIDDEN from a branch guard), and an external stay is recorded
reset role;
create or replace function t_noid() returns void language plpgsql as $$ begin perform set_config('request.jwt.claim.sub', '', false); perform set_config('request.jwt.claims', '', false); end $$;
create or replace function t_internal_extend(p_res uuid, p_co date) returns jsonb language sql security definer as $$ select fn_amend_stay_internal(p_res, p_co, 'keep_rate', 'ليلة إضافية بطلب النزيل', false) $$;
create or replace function t_night_blocked(p_res uuid) returns boolean language sql security definer as $$ select fn_extension_night_blocked(p_res) $$;
select t_login('a0000000-0000-0000-0000-000000000001', 'owner@test.local');
set role authenticated;
do $$ declare r jsonb; rid uuid; rx uuid; a text; ok1 jsonb; nb1 boolean; nb2 boolean; n0 bigint; ex jsonb; begin
  r := fn_staff_create_reservation(t_pay(t_id('cat'), t_day('D') + 180, t_day('D') + 182)); rid := (r->>'id')::uuid;
  perform t_rs(jsonb_build_object('stop_sell', true, 'cells', t_cell(t_id('cat'), t_day('D') + 183)));
  rx := (fn_staff_create_reservation(t_pay(t_id('cat'), t_day('D') + 190, t_day('D') + 192, '00000000-0000-0000-0000-000000000020', t_ext('EXT-RR-19')))->>'id')::uuid;
  perform t_rs(jsonb_build_object('stop_sell', true, 'cells', t_cell(t_id('cat'), t_day('D') + 192)));
  n0 := t_audits('reservation.restriction_recorded');
  perform t_noid();
  a := t_blocked(format('select t_internal_extend(%L, %L)', rid, t_day('D') + 184), 'VALIDATION: restriction_stop_sell%');
  ok1 := t_internal_extend(rid, t_day('D') + 183);
  ex := t_internal_extend(rx, t_day('D') + 193);
  perform t_login('a0000000-0000-0000-0000-000000000001', 'owner@test.local');
  nb1 := t_night_blocked(rid);   -- the night after the new check-out (D+183) is stop-sold, direct stay
  nb2 := t_night_blocked(rx);    -- external stay: recorded, not blocked, so still offered
  perform t_record('RR19 without a staff identity the internal extension still applies stop sell (no FORBIDDEN), records an external stay, and the offer helper hides a stop-sold night for a direct stay only',
    a = 'ok' and (ok1->>'ok')::boolean and (ex->>'ok')::boolean and t_audits('reservation.restriction_recorded') = n0 + 1 and nb1 and not nb2, a || ' ' || nb1::text || nb2::text);
exception when others then perform t_login('a0000000-0000-0000-0000-000000000001', 'owner@test.local'); perform t_record('RR19 without a staff identity the internal extension still applies stop sell (no FORBIDDEN), records an external stay, and the offer helper hides a stop-sold night for a direct stay only', false, sqlerrm); end $$;

-- RR20: switch room override (owner or manager, reason 3 to 500 chars)
do $$ declare r jsonb; rid uuid; a text; b text; c text; s jsonb; n0 bigint; v int; begin
  r := fn_staff_create_reservation(t_pay(t_id('cat'), t_day('D') + 200, t_day('D') + 203, '00000000-0000-0000-0000-000000000021', jsonb_build_object('room_id', t_id('roomA2')))); rid := (r->>'id')::uuid;
  perform t_rs(jsonb_build_object('stop_sell', true, 'cells', t_cell(t_id('cat2'), t_day('D') + 201)));
  v := (t_res(rid)).version;
  perform t_login('a0000000-0000-0000-0000-000000000002', 'sup@test.local');
  a := t_blocked(format('select fn_staff_switch_room_override(%L::jsonb)', jsonb_build_object('reservation_id', rid, 'room_id', t_id('roomB1'), 'reason', 'تبديل', 'expected_version', v, 'restriction_override_reason', 'سبب كاف')), 'FORBIDDEN: restriction_override%');
  perform t_login('a0000000-0000-0000-0000-000000000008', 'mgr@test.local');
  b := t_blocked(format('select fn_staff_switch_room(%L, %L, null, %L, %s)', rid, t_id('roomB1'), 'تبديل', v), 'VALIDATION: restriction_stop_sell%');
  c := t_blocked(format('select fn_staff_switch_room_override(%L::jsonb)', jsonb_build_object('reservation_id', rid, 'room_id', t_id('roomB1'), 'reason', 'تبديل', 'expected_version', v, 'restriction_override_reason', 'ab')), 'VALIDATION: restriction_stop_sell%');
  n0 := t_audits('reservation.restriction_override');
  s := fn_staff_switch_room_override(jsonb_build_object('reservation_id', rid, 'room_id', t_id('roomB1'), 'reason', 'تبديل', 'expected_version', v, 'restriction_override_reason', 'استثناء بموافقة الإدارة'));
  perform t_login('a0000000-0000-0000-0000-000000000001', 'owner@test.local');
  perform t_record('RR20 only an owner or manager with a reason moves a stay into a stop-sold type; the plain switch, a supervisor and a 2-character reason are refused with nothing written',
    a = 'ok' and b = 'ok' and c = 'ok' and (s->>'ok')::boolean and (t_res(rid)).room_category_id = t_id('cat2') and t_audits('reservation.restriction_override') = n0 + 1, a || b || c);
exception when others then perform t_login('a0000000-0000-0000-0000-000000000001', 'owner@test.local'); perform t_record('RR20 only an owner or manager with a reason moves a stay into a stop-sold type; the plain switch, a supervisor and a 2-character reason are refused with nothing written', false, sqlerrm); end $$;

-- RR21: a refusal leaves the whole stay untouched (reservation row, allocations, nights, charges, audit and review rows), amend and switch
do $$ declare r jsonb; rid uuid; rid2 uuid; before_a text; after_a text; before_s text; after_s text; a text; b text; begin
  r := fn_staff_create_reservation(t_pay(t_id('cat'), t_day('D') + 300, t_day('D') + 302, '00000000-0000-0000-0000-000000000021', jsonb_build_object('room_id', t_id('roomA1')))); rid := (r->>'id')::uuid;
  perform t_rs(jsonb_build_object('stop_sell', true, 'cells', t_cell(t_id('cat'), t_day('D') + 302)));
  before_a := t_state(rid);
  a := t_blocked(format('select fn_staff_amend_stay(%L, %L, %L, %L, %s)', rid, t_day('D') + 303, 'keep_rate', 'تمديد', (t_res(rid)).version), 'VALIDATION: restriction_stop_sell%');
  after_a := t_state(rid);
  perform t_rs(jsonb_build_object('stop_sell', false, 'cells', t_cell(t_id('cat'), t_day('D') + 302)));
  r := fn_staff_create_reservation(t_pay(t_id('cat'), t_day('D') + 310, t_day('D') + 313, '00000000-0000-0000-0000-000000000021', jsonb_build_object('room_id', t_id('roomA1')))); rid2 := (r->>'id')::uuid;
  perform t_rs(jsonb_build_object('stop_sell', true, 'cells', t_cell(t_id('cat2'), t_day('D') + 311)));
  before_s := t_state(rid2);
  b := t_blocked(format('select fn_staff_switch_room(%L, %L, null, %L, %s)', rid2, t_id('roomB1'), 'تبديل', (t_res(rid2)).version), 'VALIDATION: restriction_stop_sell%');
  after_s := t_state(rid2);
  perform t_rs(jsonb_build_object('stop_sell', false, 'cells', t_cell(t_id('cat2'), t_day('D') + 311)));
  perform t_record('RR21 a refused extension and a refused type switch leave the stay, its allocations, nights, charges, audit and review rows exactly as they were',
    a = 'ok' and b = 'ok' and before_a = after_a and before_s = after_s, concat_ws(' ', a, b, before_a = after_a, before_s = after_s));
exception when others then perform t_record('RR21 a refused extension and a refused type switch leave the stay, its allocations, nights, charges, audit and review rows exactly as they were', false, sqlerrm); end $$;

-- RR18: the external mode constant 'block' refuses an external booking like a direct one (the function is replaced by the superuser for this check only, then put back)
reset role;
create or replace function fn_restriction_external_mode() returns text language sql immutable as $$ select 'block'::text $$;
select t_login('a0000000-0000-0000-0000-000000000001', 'owner@test.local');
set role authenticated;
do $$ declare a text; q jsonb; begin
  a := t_create_blocked(t_pay(t_id('cat'), t_day('D') + 29, t_day('D') + 32, '00000000-0000-0000-0000-000000000020', t_ext('EXT-RR-9')), 'VALIDATION: restriction_stop_sell%');
  q := fn_quote_stay(jsonb_build_object('branch_id', '00000000-0000-0000-0000-000000000010', 'category_id', t_id('cat'), 'check_in', t_day('D') + 29, 'check_out', t_day('D') + 32, 'source_id', '00000000-0000-0000-0000-000000000020', 'external_ref', 'X'));
  perform t_record('RR18 with the constant set to block, an external booking is refused like a direct one and the quote says block', a = 'ok' and q->>'restriction_mode' = 'block', a || (q->>'restriction_mode'));
exception when others then perform t_record('RR18 with the constant set to block, an external booking is refused like a direct one and the quote says block', false, sqlerrm); end $$;
reset role;
create or replace function fn_restriction_external_mode() returns text language sql immutable as $$ select 'record_and_review'::text $$;   -- back to the migration's value
revoke all on function fn_restriction_external_mode() from public, anon, authenticated;
set role authenticated;

-- =====================================================================
-- RESULTS
-- =====================================================================
reset role;
select case when ok then 'PASS' else 'FAIL' end as result, name, left(coalesce(detail,''),150) as detail from test_results order by ok, name;
select count(*) filter (where ok) as passed, count(*) filter (where ok is not true) as failed from test_results;
\set ON_ERROR_STOP on
do $$ begin
  if (select count(*) from test_results) < 21 then raise exception 'RATE RESTRICTIONS TESTS INCOMPLETE: % of 21 checks ran', (select count(*) from test_results); end if;
  if exists (select 1 from test_results where ok is not true) then raise exception 'RATE RESTRICTIONS TESTS FAILED'; end if;
end $$;
