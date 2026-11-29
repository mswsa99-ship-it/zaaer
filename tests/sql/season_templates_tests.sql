-- =====================================================================
-- Season templates (قواعد للمواسم), bounded APPLY-only v1 candidate: named templates whose APPLY writes ordinary
-- nightly rows through the EXISTING write RPCs (fn_rate_calendar_set / fn_rate_restrictions_set) with exact cells —
-- identical output to the equivalent manual group edit; mandatory preview; drift abort; conflicts skipped by default.
-- Helpers carry the st_ prefix: the suite shares the database with earlier suites' persistent t_* helpers, and a
-- bare t_cal collides with rates_tests' t_cal (returns rate_calendar, not text), which made every later check fail.
-- Reservation reads go through a SECURITY DEFINER helper: direct table reads fail as the authenticated role.
-- Runs after rate_restrictions_tests.sql on the same database (branch 010, staff 01 owner, 02 supervisor without «rates»).
-- =====================================================================
\set ON_ERROR_STOP off
create temp table test_results(name text, ok boolean, detail text);
create or replace function st_today(p uuid) returns date language sql security definer set search_path = public as $$ select fn_branch_today(p) $$;
grant all on test_results to public;
create temp table ids(k text primary key, v uuid);
grant all on ids to public;
create or replace function st_login(p_uid uuid, p_email text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', p_uid::text, false);
  perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'email', p_email)::text, false);
end $$;
create or replace function st_record(p_name text, p_ok boolean, p_detail text default null) returns void language sql security definer set search_path = public as $$
  insert into test_results values (p_name, p_ok, p_detail);
$$;
create or replace function st_id(p_k text) returns uuid language sql security definer set search_path = public as $$ select v from ids where k = p_k $$;
create or replace function st_count(p_sql text) returns bigint language plpgsql security definer set search_path = public as $$ declare n bigint; begin execute p_sql into n; return n; end $$;
create or replace function st_fails(p_sql text, p_like text) returns text language plpgsql as $$
begin
  execute p_sql;
  return 'accepted';
exception when others then
  return case when sqlerrm like p_like then 'ok' else sqlerrm end;
end $$;
create or replace function st_cal(p_cat uuid, p_night date) returns text language sql security definer set search_path = public as $$
  select coalesce((select price_halalas::text from rate_calendar where category_id = p_cat and night = p_night), '-')
      || ':' || coalesce((select concat_ws(',', min_stay, closed_to_arrival, stop_sell) from rate_restrictions where category_id = p_cat and night = p_night), '-')
$$;
create or replace function st_audits(p_action text) returns bigint language sql security definer set search_path = public as $$ select count(*) from audit_events where action = p_action $$;
create or replace function st_seasons() returns bigint language sql security definer set search_path = public as $$ select count(*) from season_rules $$;
-- a reservation and its nights, hashed, without exposing the tables to the authenticated role
create or replace function st_res_hash(p uuid) returns text language sql security definer set search_path = public as $$
  select md5(coalesce((select to_jsonb(x)::text from reservations x where x.id = p), '')
        || coalesce((select string_agg(to_jsonb(x)::text, '|' order by x.id) from reservation_nights x where x.reservation_id = p), ''))
$$;
create temp table days(k text primary key, v date); grant all on days to public;
insert into days values ('D', st_today('00000000-0000-0000-0000-000000000010') + 300);
create or replace function st_day(p_k text) returns date language sql security definer set search_path = public as $$ select v from days where k = p_k $$;

-- ---------------------------------------------------------------- fixtures
select st_login('a0000000-0000-0000-0000-000000000001', 'owner@test.local');
set role authenticated;
do $$ declare r jsonb; begin
  r := fn_admin_upsert_room_category(jsonb_build_object('branch_id', '00000000-0000-0000-0000-000000000010', 'name_ar', 'نوع المواسم أ', 'base_capacity', 2, 'max_capacity', 3, 'base_price_halalas', 20000, 'min_nightly_halalas', 15000, 'price_mode', 'unified'));
  insert into ids values ('catA', (r->>'id')::uuid);
  r := fn_admin_upsert_room_category(jsonb_build_object('branch_id', '00000000-0000-0000-0000-000000000010', 'name_ar', 'نوع المواسم ب', 'base_capacity', 2, 'max_capacity', 3, 'base_price_halalas', 20000, 'min_nightly_halalas', 15000, 'price_mode', 'unified'));
  insert into ids values ('catB', (r->>'id')::uuid);
end $$;

-- ST01: save, read, delete a template; the template itself never writes a nightly value
do $$ declare r jsonb; sid uuid; before_cal bigint; before_rr bigint; begin
  before_cal := st_count('select count(*) from rate_calendar'); before_rr := st_count('select count(*) from rate_restrictions');
  -- restricted to catA: ST03's manual equivalent runs on catB, and ST12 adds more types later — an all-types
  -- season would make both fixtures interfere with this one's cells
  r := fn_season_save(jsonb_build_object('branch_id', '00000000-0000-0000-0000-000000000010', 'name', 'موسم الاختبار', 'category_ids', jsonb_build_array(st_id('catA')), 'from_date', st_day('D') + 10, 'to_date', st_day('D') + 13, 'price_halalas', 25000, 'min_stay', 2, 'reason', 'اختبار'));
  sid := (r->>'id')::uuid; insert into ids values ('season', sid);
  r := fn_seasons('00000000-0000-0000-0000-000000000010');
  perform st_record('ST01 a season template saves and reads back with its payload, and saving it writes no nightly value',
    jsonb_array_length(r->'rows') >= 1 and (select count(*) from jsonb_array_elements(r->'rows') e where e->>'name' = 'موسم الاختبار' and (e->>'price_halalas')::bigint = 25000 and (e->>'min_stay')::int = 2) = 1
    and st_count('select count(*) from rate_calendar') = before_cal and st_count('select count(*) from rate_restrictions') = before_rr
    and st_audits('seasons.saved') = 1, r::text);
exception when others then perform st_record('ST01 a season template saves and reads back with its payload, and saving it writes no nightly value', false, sqlerrm); end $$;

-- ST02: grant gating — the supervisor has no «rates» grant: every season function refuses and nothing is written
do $$ declare a text; b text; c text; d text; n bigint; begin
  n := st_seasons();
  perform st_login('a0000000-0000-0000-0000-000000000002', 'sup@test.local');
  a := st_fails(format('select fn_seasons(%L)', '00000000-0000-0000-0000-000000000010'), 'FORBIDDEN%');
  b := st_fails(format('select fn_season_save(%L::jsonb)', jsonb_build_object('branch_id', '00000000-0000-0000-0000-000000000010', 'name', 'x', 'from_date', st_day('D'), 'to_date', st_day('D') + 1, 'price_halalas', 100)), 'FORBIDDEN%');
  c := st_fails(format('select fn_season_preview(%L::jsonb)', jsonb_build_object('season_id', st_id('season'))), 'FORBIDDEN%');
  d := st_fails(format('select fn_season_apply(%L::jsonb)', jsonb_build_object('season_id', st_id('season'), 'expected_digest', 'x')), 'FORBIDDEN%');
  perform st_login('a0000000-0000-0000-0000-000000000001', 'owner@test.local');
  perform st_record('ST02 without the «rates» grant every season function refuses (read, save, preview, apply) and no template appears',
    a = 'ok' and b = 'ok' and c = 'ok' and d = 'ok' and st_seasons() = n, a || b || c || d);
exception when others then perform st_record('ST02 without the «rates» grant every season function refuses (read, save, preview, apply) and no template appears', false, sqlerrm); end $$;

-- ST03: apply equals the equivalent manual group edit — same nightly rows on a parallel category, same audit actions
do $$ declare p jsonb; a jsonb; cells jsonb; ok boolean; b_ru bigint; b_rr bigint; b_sa bigint; begin
  b_ru := st_audits('rates.updated'); b_rr := st_audits('rates.restrictions_updated'); b_sa := st_audits('seasons.applied');
  p := fn_season_preview(jsonb_build_object('season_id', st_id('season')));
  a := fn_season_apply(jsonb_build_object('season_id', st_id('season'), 'expected_digest', p->>'digest', 'reason', 'اختبار التطبيق'));
  -- the manual equivalent on the parallel category (catB, which the season does NOT cover), same cells
  select jsonb_agg(jsonb_build_object('category_id', st_id('catB'), 'night', g)) into cells
    from generate_series(st_day('D') + 10, st_day('D') + 13, interval '1 day') g;
  perform fn_rate_calendar_set(jsonb_build_object('branch_id', '00000000-0000-0000-0000-000000000010', 'cells', cells, 'price_halalas', 25000, 'reason', 'يدوي'));
  perform fn_rate_restrictions_set(jsonb_build_object('branch_id', '00000000-0000-0000-0000-000000000010', 'cells', cells, 'min_stay', 2, 'reason', 'يدوي'));
  ok := true;
  for i in 0..3 loop
    ok := ok and st_cal(st_id('catA'), st_day('D') + 10 + i) = st_cal(st_id('catB'), st_day('D') + 10 + i)
           and st_cal(st_id('catA'), st_day('D') + 10 + i) like '25000:%';
  end loop;
  -- delta assertions: this test's own apply + manual pair add exactly two rates.updated and two restrictions_updated lines
  perform st_record('ST03 an applied season writes exactly what the equivalent manual group edit writes (price and restriction per night), with its audit line naming the season',
    ok and st_audits('rates.updated') = b_ru + 2 and st_audits('rates.restrictions_updated') = b_rr + 2 and st_audits('seasons.applied') = b_sa + 1
    and st_count(format('select count(*) from audit_events where action = ''seasons.applied'' and entity_id = %L', st_id('season'))) = 1,
    st_cal(st_id('catA'), st_day('D') + 10) || ' vs ' || st_cal(st_id('catB'), st_day('D') + 10));
exception when others then perform st_record('ST03 an applied season writes exactly what the equivalent manual group edit writes (price and restriction per night), with its audit line naming the season', false, sqlerrm); end $$;

-- ST04: a differing explicit value is a conflict — skipped by default, replaced only when overwrite is chosen
do $$ declare p jsonb; a jsonb; s2 uuid; begin
  -- a fresh season over new nights; one night already carries a manual price
  perform fn_rate_calendar_set(jsonb_build_object('branch_id', '00000000-0000-0000-0000-000000000010', 'cells',
    jsonb_build_array(jsonb_build_object('category_id', st_id('catA'), 'night', st_day('D') + 22)), 'price_halalas', 30000, 'reason', 'يدوي'));
  s2 := (fn_season_save(jsonb_build_object('branch_id', '00000000-0000-0000-0000-000000000010', 'name', 'موسم التعارض', 'category_ids', jsonb_build_array(st_id('catA')), 'from_date', st_day('D') + 20, 'to_date', st_day('D') + 23, 'price_halalas', 28000)) ->>'id')::uuid;
  insert into ids values ('season2', s2);
  p := fn_season_preview(jsonb_build_object('season_id', s2));
  a := fn_season_apply(jsonb_build_object('season_id', s2, 'expected_digest', p->>'digest'));
  perform st_record('ST04 the preview counts the manual price as a conflict; the default apply skips it and reports the skip',
    (p->>'change')::int = 3 and (p->>'conflicts')::int = 1 and (a->>'conflicts_skipped')::int = 1
    and st_cal(st_id('catA'), st_day('D') + 22) like '30000:%' and st_cal(st_id('catA'), st_day('D') + 21) like '28000:%',
    p::text || ' / ' || a::text || ' / ' || st_cal(st_id('catA'), st_day('D') + 22));
  -- overwrite, confirmed against a fresh preview
  p := fn_season_preview(jsonb_build_object('season_id', s2, 'overwrite', true));
  a := fn_season_apply(jsonb_build_object('season_id', s2, 'overwrite', true, 'expected_digest', p->>'digest'));
  perform st_record('ST04b with overwrite chosen, the conflict cell is replaced and the preview counts match the write',
    (p->>'conflicts')::int = 1 and (a->>'conflicts_skipped')::int = 0 and st_cal(st_id('catA'), st_day('D') + 22) like '28000:%',
    p::text || ' / ' || a::text || ' / ' || st_cal(st_id('catA'), st_day('D') + 22));
exception when others then perform st_record('ST04 the preview counts the manual price as a conflict; the default apply skips it and reports the skip', false, sqlerrm); end $$;

-- ST05: past nights are never part of the plan
do $$ declare s3 uuid; p jsonb; begin
  s3 := (fn_season_save(jsonb_build_object('branch_id', '00000000-0000-0000-0000-000000000010', 'name', 'موسم ماضٍ', 'category_ids', jsonb_build_array(st_id('catB')), 'from_date', st_today('00000000-0000-0000-0000-000000000010') - 3, 'to_date', st_today('00000000-0000-0000-0000-000000000010') + 1, 'stop_sell', true)) ->>'id')::uuid;
  p := fn_season_preview(jsonb_build_object('season_id', s3));
  perform st_record('ST05 a season reaching into the past plans only today and tomorrow; nothing past is touched',
    (p->>'change')::int = 2 and (p->>'conflicts')::int = 0, p::text);
exception when others then perform st_record('ST05 a season reaching into the past plans only today and tomorrow; nothing past is touched', false, sqlerrm); end $$;

-- ST06: apply refuses a fingerprint the manager never confirmed, and writes nothing
do $$ declare a text; before_cal bigint; begin
  before_cal := st_count('select count(*) from rate_calendar');
  a := st_fails(format('select fn_season_apply(%L::jsonb)', jsonb_build_object('season_id', st_id('season2'), 'expected_digest', 'deadbeef')), 'VALIDATION: preview_stale%');
  perform st_record('ST06 an apply whose digest is not the current recompute aborts with preview_stale and writes nothing',
    a = 'ok' and st_count('select count(*) from rate_calendar') = before_cal, a);
exception when others then perform st_record('ST06 an apply whose digest is not the current recompute aborts with preview_stale and writes nothing', false, sqlerrm); end $$;

-- ST10: equal-count drift — the SAME change/conflict counts but different cells/values — is still rejected.
-- A fresh season over four untouched nights, so a cleared price reads as a free cell again.
do $$ declare s10 uuid; p0 jsonb; p1 jsonb; a text; b jsonb; begin
  s10 := (fn_season_save(jsonb_build_object('branch_id', '00000000-0000-0000-0000-000000000010', 'name', 'موسم الانجراف', 'category_ids', jsonb_build_array(st_id('catA')), 'from_date', st_day('D') + 40, 'to_date', st_day('D') + 43, 'price_halalas', 28000)) ->>'id')::uuid;
  insert into ids values ('season10', s10);
  -- world 0: D+41 carries a differing manual price (conflict); the other three nights are free (change)
  perform fn_rate_calendar_set(jsonb_build_object('branch_id', '00000000-0000-0000-0000-000000000010', 'cells',
    jsonb_build_array(jsonb_build_object('category_id', st_id('catA'), 'night', st_day('D') + 41)), 'price_halalas', 28001, 'reason', 'يدوي'));
  p0 := fn_season_preview(jsonb_build_object('season_id', s10));
  -- drift to world 1 with IDENTICAL counts: clear D+41 (conflict becomes a free cell) and hand-set D+40 (free becomes a conflict)
  perform fn_rate_calendar_set(jsonb_build_object('branch_id', '00000000-0000-0000-0000-000000000010', 'cells',
    jsonb_build_array(jsonb_build_object('category_id', st_id('catA'), 'night', st_day('D') + 41)), 'clear', 'price', 'reason', 'يدوي'));
  perform fn_rate_calendar_set(jsonb_build_object('branch_id', '00000000-0000-0000-0000-000000000010', 'cells',
    jsonb_build_array(jsonb_build_object('category_id', st_id('catA'), 'night', st_day('D') + 40)), 'price_halalas', 28002, 'reason', 'يدوي'));
  p1 := fn_season_preview(jsonb_build_object('season_id', s10));
  perform st_record('ST10 the drift keeps the preview counts identical (3 to change, 1 conflict) but moves them to different cells with different values',
    (p0->>'change')::int = 3 and (p0->>'conflicts')::int = 1 and (p1->>'change')::int = 3 and (p1->>'conflicts')::int = 1
    and p0->>'digest' <> p1->>'digest', p0::text || ' / ' || p1::text);
  -- an apply confirmed against world 0 must refuse in world 1, write nothing, and a fresh preview+apply must then work
  a := st_fails(format('select fn_season_apply(%L::jsonb)', jsonb_build_object('season_id', s10, 'expected_digest', p0->>'digest')), 'VALIDATION: preview_stale%');
  b := fn_season_apply(jsonb_build_object('season_id', s10, 'expected_digest', p1->>'digest'));
  perform st_record('ST10b equal-count drift (different cells/values, same counts) is rejected and nothing moves; the fresh-preview apply writes only the change cells and keeps the conflict',
    a = 'ok'
    and st_cal(st_id('catA'), st_day('D') + 40) like '28002:%' and st_cal(st_id('catA'), st_day('D') + 41) like '28000:%'
    and st_cal(st_id('catA'), st_day('D') + 42) like '28000:%' and (b->>'conflicts_skipped')::int = 1,
    a || ' / ' || b::text);
  perform fn_season_delete(jsonb_build_object('id', s10));
exception when others then perform st_record('ST10b equal-count drift (different cells/values, same counts) is rejected and nothing moves; the fresh-preview apply writes only the change cells and keeps the conflict', false, sqlerrm); end $$;

-- ST11: another tenant never sees or applies the season; a category from another branch is refused
do $$ declare a text; b text; begin
  perform st_login('a0000000-0000-0000-0000-000000000005', 'owner2@test.local');   -- the other hotel's owner (org 00..02)
  a := st_fails(format('select fn_season_preview(%L::jsonb)', jsonb_build_object('season_id', st_id('season'))), 'VALIDATION: season%');
  b := st_fails(format('select fn_season_apply(%L::jsonb)', jsonb_build_object('season_id', st_id('season'), 'expected_digest', 'x')), 'VALIDATION: season%');
  perform st_login('a0000000-0000-0000-0000-000000000001', 'owner@test.local');
  perform st_record('ST11 a season is invisible and unapplicable to another hotel (preview and apply both refuse)',
    a = 'ok' and b = 'ok', a || b);
exception when others then perform st_record('ST11 a season is invisible and unapplicable to another hotel (preview and apply both refuse)', false, sqlerrm); end $$;

-- ST12: the write cap is surfaced at preview, before any apply attempt
do $$ declare sid uuid; a text; begin
  for i in 1..6 loop
    perform fn_admin_upsert_room_category(jsonb_build_object('branch_id', '00000000-0000-0000-0000-000000000010', 'name_ar', 'نوع السقف ' || i, 'base_capacity', 2, 'max_capacity', 3, 'base_price_halalas', 20000, 'min_nightly_halalas', 15000, 'price_mode', 'unified'));
  end loop;
  -- every active type of the branch (2 + 6 = 8) x 731 nights > 5000 planned writes
  sid := (fn_season_save(jsonb_build_object('branch_id', '00000000-0000-0000-0000-000000000010', 'name', 'موسم السقف', 'from_date', st_day('D'), 'to_date', st_day('D') + 730, 'price_halalas', 21000)) ->>'id')::uuid;
  a := st_fails(format('select fn_season_preview(%L::jsonb)', jsonb_build_object('season_id', sid)), 'VALIDATION: too_many_cells%');
  perform st_record('ST12 a season whose write set would exceed the shared RPCs'' 5000-cell cap is refused at preview with the same clear code',
    a = 'ok', a);
  perform fn_season_delete(jsonb_build_object('id', sid));
exception when others then perform st_record('ST12 a season whose write set would exceed the shared RPCs'' 5000-cell cap is refused at preview with the same clear code', false, sqlerrm); end $$;

-- ST07: re-applying an already-applied season changes nothing, so it refuses with VALIDATION: cells
do $$ declare p jsonb; a text; begin
  p := fn_season_preview(jsonb_build_object('season_id', st_id('season')));
  a := st_fails(format('select fn_season_apply(%L::jsonb)', jsonb_build_object('season_id', st_id('season'), 'expected_digest', p->>'digest')), 'VALIDATION: cells%');
  perform st_record('ST07 re-applying an applied season shows zero change and refuses (VALIDATION: cells) instead of rewriting',
    (p->>'change')::int = 0 and a = 'ok', p::text || ' / ' || a);
exception when others then perform st_record('ST07 re-applying an applied season shows zero change and refuses (VALIDATION: cells) instead of rewriting', false, sqlerrm); end $$;

-- ST08: a booked stay inside the season's range is untouched by the apply
do $$ declare r jsonb; rid uuid; st text; s4 uuid; p jsonb; a jsonb; begin
  r := fn_staff_create_reservation(jsonb_build_object('branch_id', '00000000-0000-0000-0000-000000000010', 'category_id', st_id('catB'), 'check_in', st_day('D') + 30, 'check_out', st_day('D') + 32,
        'guest_phone', '0557770001', 'guest_name', 'ضيف الموسم', 'source_id', '00000000-0000-0000-0000-000000000021'));
  rid := (r->>'id')::uuid;
  st := st_res_hash(rid);
  s4 := (fn_season_save(jsonb_build_object('branch_id', '00000000-0000-0000-0000-000000000010', 'name', 'موسم الحجز', 'category_ids', jsonb_build_array(st_id('catB')), 'from_date', st_day('D') + 30, 'to_date', st_day('D') + 32, 'price_halalas', 26000)) ->>'id')::uuid;
  p := fn_season_preview(jsonb_build_object('season_id', s4));
  a := fn_season_apply(jsonb_build_object('season_id', s4, 'expected_digest', p->>'digest'));
  perform st_record('ST08 an apply over a booked stay changes the calendar price but never the reservation or its nights',
    st = st_res_hash(rid) and st_cal(st_id('catB'), st_day('D') + 30) like '26000:%', a::text);
exception when others then perform st_record('ST08 an apply over a booked stay changes the calendar price but never the reservation or its nights', false, sqlerrm); end $$;

-- ST09: deleting a template removes only the template
do $$ declare before_cal bigint; before_s bigint; a1 bigint; d1 bigint; begin
  before_cal := st_count('select count(*) from rate_calendar'); before_s := st_seasons(); a1 := st_audits('seasons.applied'); d1 := st_audits('seasons.deleted');
  perform fn_season_delete(jsonb_build_object('id', st_id('season2'), 'reason', 'انتهى'));
  perform st_record('ST09 deleting a season removes only the template; nightly values and prior apply audit lines stay',
    st_seasons() = before_s - 1 and st_count('select count(*) from rate_calendar') = before_cal
    and st_audits('seasons.applied') = a1 and st_audits('seasons.deleted') = d1 + 1, null);
exception when others then perform st_record('ST09 deleting a season removes only the template; nightly values and prior apply audit lines stay', false, sqlerrm); end $$;

-- =====================================================================
-- RESULTS
-- =====================================================================
reset role;
select case when ok then 'PASS' else 'FAIL' end as result, name, left(coalesce(detail,''),150) as detail from test_results order by ok, name;
select count(*) filter (where ok) as passed, count(*) filter (where ok is not true) as failed from test_results;
\set ON_ERROR_STOP on
do $$ begin
  if (select count(*) from test_results) < 14 then raise exception 'SEASON TEMPLATES TESTS INCOMPLETE: % of 14 checks ran', (select count(*) from test_results); end if;
  if exists (select 1 from test_results where ok is not true) then raise exception 'SEASON TEMPLATES TESTS FAILED'; end if;
end $$;
