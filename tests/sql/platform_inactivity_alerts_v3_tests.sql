-- DRAFT v3 platform inactivity alerts: two-phase equivalence tests (main 2026-11-29 11:59).
-- Self-contained synthetic tenants, rolled back. Convention: PASS|/FAIL| rows + fail-loud end check.
-- These pin the v3 behavior central asked to be specified (review 11:30, evidence bundle v3a §7):
--   T14: phase-1-active org skips the data sweep; a NEWER data write cannot change the verdict;
--        skip is proven by last_staff_data_computed_at staying NULL with a fresh data row present.
--   T15: unresolved-writer probes are skipped on the phase-1-active path (active stays false,
--        never NULL), matching the frozen v2 gate condition.
--   T16: a later phase-1-active pass RETAINS the silent-path exact data max and its as-of
--        (no null-overwrite, no recompute), and has_data never regresses.
\set ON_ERROR_STOP on
begin;

create temp table res(name text primary key, ok boolean, detail text);

insert into organizations(id,name_ar) values
  ('fb900000-0000-4000-8000-0000000000c1','فندق طور أول اختبار'),
  ('fb900000-0000-4000-8000-0000000000d1','فندق مختلط نشط اختبار'),
  ('fb900000-0000-4000-8000-0000000000e1','فندق احتفاظ اختبار');
update organizations set created_at = now() - interval '72 hours' where id in ('fb900000-0000-4000-8000-0000000000c1','fb900000-0000-4000-8000-0000000000d1','fb900000-0000-4000-8000-0000000000e1');
insert into branches(id,organization_id,name_ar) values
  ('fb910000-0000-4000-8000-0000000000c1','fb900000-0000-4000-8000-0000000000c1','فرع ج'),
  ('fb910000-0000-4000-8000-0000000000d1','fb900000-0000-4000-8000-0000000000d1','فرع د'),
  ('fb910000-0000-4000-8000-0000000000e1','fb900000-0000-4000-8000-0000000000e1','فرع هـ');
insert into auth.users(id,email,email_confirmed_at,created_at,last_sign_in_at) values
  ('fb920000-0000-4000-8000-0000000000c1','inact-c@test.invalid',now(),now(),now() - interval '1 hour'),
  ('fb920000-0000-4000-8000-0000000000d1','inact-d@test.invalid',now(),now(),now()),
  ('fb920000-0000-4000-8000-0000000000e1','inact-e@test.invalid',now(),now(),now() - interval '72 hours');
insert into staff_profiles(id,auth_user_id,organization_id,full_name,email,role) values
  ('fb930000-0000-4000-8000-0000000000c1','fb920000-0000-4000-8000-0000000000c1','fb900000-0000-4000-8000-0000000000c1','مالك ج','inact-c@test.invalid','owner'),
  ('fb930000-0000-4000-8000-0000000000d1','fb920000-0000-4000-8000-0000000000d1','fb900000-0000-4000-8000-0000000000d1','مالك د','inact-d@test.invalid','owner'),
  ('fb930000-0000-4000-8000-0000000000e1','fb920000-0000-4000-8000-0000000000e1','fb900000-0000-4000-8000-0000000000e1','مالك هـ','inact-e@test.invalid','owner');

insert into platform_operators(auth_user_id, full_name) values
  (md5('auth:op:test')::uuid, 'مشغّل اختبار');
select set_config('request.jwt.claim.sub', md5('auth:op:test')::text, true);
select set_config('request.jwt.claims', json_build_object('sub', md5('auth:op:test'))::text, true);

-- T14: phase-1-active (login 1h ago) + a NEWER data write (branches.updated_at = now()):
-- verdict false via login, and the skip is proven: probes never ran, so staff_data_within_48h
-- is false and last_staff_data_computed_at is NULL even though fresh data exists.
do $$
declare vc uuid := 'fb900000-0000-4000-8000-0000000000c1'::uuid; r jsonb; eb jsonb;
begin
  update branches set updated_at = now() where organization_id = vc;
  perform fn_platform_activity_refresh(true);
  r := fn_platform_inactive_alerts();
  select e into eb from jsonb_array_elements(r) e where (e->>'id')::uuid = vc;
  insert into res values('T14 phase-1 active skips data sweep; newer data write cannot change verdict',
    not (eb->>'alert_48h')::boolean
    and (eb->>'alert_reason') = 'staff_activity_within_48h'
    and (eb->>'staff_data_within_48h') = 'false'
    and (eb->>'last_staff_data_computed_at') is null
    and (eb->>'has_data') = 'true',
    'C=' || coalesce(eb->>'alert_48h','NULL') || '/' || (eb->>'alert_reason')
      || ' within=' || coalesce(eb->>'staff_data_within_48h','NULL')
      || ' computed_at=' || coalesce(eb->>'last_staff_data_computed_at','NULL'));
end $$;

-- T15: phase-1-active (fresh login) + recent MIXED-table activity: verdict false, NOT NULL.
-- The unresolved-writer gate is skipped on the phase-1-active path (as in frozen v2).
do $$
declare vd uuid := 'fb900000-0000-4000-8000-0000000000d1'::uuid;
        vconv uuid; r jsonb; eb jsonb;
begin
  insert into conversations(organization_id) values (vd) returning id into vconv;
  insert into conversation_messages(organization_id, conversation_id, sender, content)
    values (vd, vconv, 'guest', 'اختبار');
  perform fn_platform_activity_refresh(true);
  r := fn_platform_inactive_alerts();
  select e into eb from jsonb_array_elements(r) e where (e->>'id')::uuid = vd;
  insert into res values('T15 fresh login + recent mixed activity: false, unresolved gate skipped',
    not (eb->>'alert_48h')::boolean
    and (eb->>'alert_reason') = 'staff_activity_within_48h',
    'D=' || coalesce(eb->>'alert_48h','NULL') || '/' || (eb->>'alert_reason'));
end $$;

-- T16: silent-path exact max is RETAINED across a later phase-1-active pass.
-- E goes silent 72h (alert true, data max computed), then logs in (alert false); the second
-- pass must keep last_staff_data_at and last_staff_data_computed_at byte-identical.
do $$
declare ve uuid := 'fb900000-0000-4000-8000-0000000000e1'::uuid;
        p record; r jsonb; eb jsonb;
        v_max_before timestamptz; v_computed_before timestamptz;
        v_max_after timestamptz; v_computed_after timestamptz;
begin
  for p in select table_name, column_name from platform_activity_inventory where included loop
    if to_regclass('public.'||p.table_name) is null then continue; end if;
    execute format('update %I set %I = now() - interval ''72 hours'' where organization_id = $1' || case when p.table_name = 'staff_profiles' then ' and not is_system' else '' end, p.table_name, p.column_name)
      using ve;
  end loop;
  -- 0167 setup: the hidden system staff row is guarded (never updated); a 72h-old hotel has a 72h-old system row, so recreate it with that age (insert is unguarded)
  perform set_config('app.hotel_exit','on',true); delete from staff_profiles where is_system and organization_id = ve; perform set_config('app.hotel_exit','',true);
  insert into staff_profiles(organization_id, full_name, email, role, is_active, is_system, created_at, updated_at) select id, 'sys', 'system-' || id::text || '@operator.invalid', 'owner', false, true, now() - interval '72 hours', now() - interval '72 hours' from organizations where id = ve;
  perform fn_platform_activity_refresh(true);
  r := fn_platform_inactive_alerts();
  select e into eb from jsonb_array_elements(r) e where (e->>'id')::uuid = ve;
  v_max_before := (eb->>'last_staff_data_at')::timestamptz;
  v_computed_before := (eb->>'last_staff_data_computed_at')::timestamptz;
  -- E is now definitively silent: true with the exact reason, max computed
  if not ((eb->>'alert_48h')::boolean and (eb->>'alert_reason') = 'no_staff_login_action_or_data_for_48h'
          and v_computed_before is not null) then
    insert into res values('T16 silent-path baseline (precondition)',
      false, 'E-baseline=' || coalesce(eb->>'alert_48h','NULL') || '/' || (eb->>'alert_reason'));
    return;
  end if;
  -- E logs in; the next pass is phase-1-active and must NOT touch the retained data max
  update auth.users set last_sign_in_at = now()
   where id = 'fb920000-0000-4000-8000-0000000000e1';
  perform fn_platform_activity_refresh(true);
  r := fn_platform_inactive_alerts();
  select e into eb from jsonb_array_elements(r) e where (e->>'id')::uuid = ve;
  v_max_after := (eb->>'last_staff_data_at')::timestamptz;
  v_computed_after := (eb->>'last_staff_data_computed_at')::timestamptz;
  insert into res values('T16 later phase-1 pass retains silent-path data max + as-of, verdict flips false',
    not (eb->>'alert_48h')::boolean
    and v_max_after is not distinct from v_max_before
    and v_computed_after is not distinct from v_computed_before
    and (eb->>'has_data') = 'true',
    'E=' || coalesce(eb->>'alert_48h','NULL')
      || ' max_retained=' || (v_max_after is not distinct from v_max_before)
      || ' asof_retained=' || (v_computed_after is not distinct from v_computed_before));
end $$;

select case when ok then 'PASS' else 'FAIL' end || ' | ' || name || ' | ' || detail from res order by name;
do $$
declare fails int;
begin
  select count(*) into fails from res where not ok;
  if fails > 0 then raise exception 'platform inactivity v3 tests FAILED: %', fails; end if;
end $$;
rollback;
