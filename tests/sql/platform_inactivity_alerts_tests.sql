-- DRAFT v2 platform inactivity alerts: writer-boundary tests (main 2026-11-29 09:08).
-- Self-contained synthetic tenants, rolled back. Convention: PASS|/FAIL| rows + fail-loud end check.
\set ON_ERROR_STOP on
begin;

create temp table res(name text primary key, ok boolean, detail text);

-- synthetic tenants: A stays active, B goes silent; one owner account each
insert into organizations(id,name_ar) values
  ('fb900000-0000-4000-8000-0000000000a1','فندق نشط اختبار'),
  ('fb900000-0000-4000-8000-0000000000b1','فندق مهجور اختبار');
-- tenant B registered 72h ago (the 48h window is measured from registration for accounts with no activity)
update organizations set created_at = now() - interval '72 hours' where id = 'fb900000-0000-4000-8000-0000000000b1';
insert into branches(id,organization_id,name_ar) values
  ('fb910000-0000-4000-8000-0000000000a1','fb900000-0000-4000-8000-0000000000a1','فرع أ'),
  ('fb910000-0000-4000-8000-0000000000b1','fb900000-0000-4000-8000-0000000000b1','فرع ب');
insert into auth.users(id,email,email_confirmed_at,created_at,last_sign_in_at) values
  ('fb920000-0000-4000-8000-0000000000a1','inact-a@test.invalid',now(),now(),now()),
  ('fb920000-0000-4000-8000-0000000000b1','inact-b@test.invalid',now(),now(),now());
insert into staff_profiles(id,auth_user_id,organization_id,full_name,email,role) values
  ('fb930000-0000-4000-8000-0000000000a1','fb920000-0000-4000-8000-0000000000a1','fb900000-0000-4000-8000-0000000000a1','مالك أ','inact-a@test.invalid','owner'),
  ('fb930000-0000-4000-8000-0000000000b1','fb920000-0000-4000-8000-0000000000b1','fb900000-0000-4000-8000-0000000000b1','مالك ب','inact-b@test.invalid','owner');
insert into audit_events(organization_id,branch_id,actor_id,action) values
  ('fb900000-0000-4000-8000-0000000000a1','fb910000-0000-4000-8000-0000000000a1','fb930000-0000-4000-8000-0000000000a1','test_action'),
  ('fb900000-0000-4000-8000-0000000000b1','fb910000-0000-4000-8000-0000000000b1','fb930000-0000-4000-8000-0000000000b1','test_action');

insert into platform_operators(auth_user_id, full_name) values
  (md5('auth:op:test')::uuid, 'مشغّل اختبار');

-- T1: non-operator is refused (42501)
do $$
declare r jsonb;
begin
  begin
    perform set_config('request.jwt.claim.sub', md5('auth:90:owner')::text, true);
    perform set_config('request.jwt.claims', json_build_object('sub', md5('auth:90:owner'))::text, true);
    r := fn_platform_inactive_alerts();
    insert into res values('T1 non-operator refused', false, 'no exception');
  exception when insufficient_privilege then
    insert into res values('T1 non-operator refused', true, '42501');
  end;
end $$;
select set_config('request.jwt.claim.sub', md5('auth:op:test')::text, true);
select set_config('request.jwt.claims', json_build_object('sub', md5('auth:op:test'))::text, true);

-- T2: fresh tenants => coverage complete, has_data, alert false (org-creation seed = first activity)
do $$
declare r jsonb; bad int;
begin
  r := fn_platform_inactive_alerts();
  select count(*) into bad from jsonb_array_elements(r) e
    where (e->>'id') in ('fb900000-0000-4000-8000-0000000000a1','fb900000-0000-4000-8000-0000000000b1')
      and ((e->>'coverage') <> 'complete' or (e->>'alert_48h') is distinct from 'false'
           or (e->>'has_data') is distinct from 'true');
  insert into res values('T2 fresh tenants: complete coverage, has_data, alert false', bad = 0, 'bad=' || bad);
end $$;

-- T3: backdate tenant B across every included (staff) pair + login + audit => alert true; A untouched
do $$
declare vb uuid := 'fb900000-0000-4000-8000-0000000000b1'::uuid;
        va uuid := 'fb900000-0000-4000-8000-0000000000a1'::uuid;
        p record; r jsonb; eb jsonb; ea jsonb;
begin
  for p in select table_name, column_name from platform_activity_inventory where included loop
    if to_regclass('public.'||p.table_name) is null then continue; end if;
    execute format('update %I set %I = now() - interval ''72 hours'' where organization_id = $1' || case when p.table_name = 'staff_profiles' then ' and not is_system' else '' end, p.table_name, p.column_name)
      using vb;
  end loop;
  -- 0167 setup: the hidden system staff row is guarded (never updated); a 72h-old hotel has a 72h-old system row, so recreate it with that age (insert is unguarded)
  perform set_config('app.hotel_exit','on',true); delete from staff_profiles where is_system and organization_id = vb; perform set_config('app.hotel_exit','',true);
  insert into staff_profiles(organization_id, full_name, email, role, is_active, is_system, created_at, updated_at) select id, 'sys', 'system-' || id::text || '@operator.invalid', 'owner', false, true, now() - interval '72 hours', now() - interval '72 hours' from organizations where id = vb;
  update auth.users set last_sign_in_at = now() - interval '72 hours'
   where id in (select auth_user_id from staff_profiles where organization_id = vb);
  -- audit rows are immutable (0088) — age them the way the load fixture writes shaped rows:
  -- session_replication_role=replica skips the immutability trigger inside this rolled-back test
  perform set_config('session_replication_role','replica',true);
  update audit_events set created_at = now() - interval '72 hours' where organization_id = vb;
  perform set_config('session_replication_role','origin',true);
  perform fn_platform_activity_refresh(true);
  r := fn_platform_inactive_alerts();
  select e into eb from jsonb_array_elements(r) e where (e->>'id')::uuid = vb;
  select e into ea from jsonb_array_elements(r) e where (e->>'id')::uuid = va;
  insert into res values('T3 tenant B silent 72h: alert true; tenant A untouched: false',
    (eb->>'alert_48h')::boolean and (eb->>'alert_reason') = 'no_staff_login_action_or_data_for_48h'
    and not (ea->>'alert_48h')::boolean,
    'B=' || coalesce((eb->>'alert_48h'),'NULL') || '/' || (eb->>'alert_reason') || ' A=' || coalesce((ea->>'alert_48h'),'NULL'));
end $$;

-- T4: guest traffic does NOT mask staff absence (guest-only tables + null-actor guest audit rows)
do $$
declare vb uuid := 'fb900000-0000-4000-8000-0000000000b1'::uuid; r jsonb; eb jsonb;
begin
  insert into guest_lookup_attempts(organization_id, external_ref, ok) values (vb, 'ref-1', true);
  insert into guest_phone_challenges(organization_id, phone, code_hash) values (vb, '+966500000001', 'hash1');
  insert into audit_events(organization_id, actor_id, action) values (vb, null, 'guest_verified_lookup');
  perform fn_platform_activity_refresh(true);
  r := fn_platform_inactive_alerts();
  select e into eb from jsonb_array_elements(r) e where (e->>'id')::uuid = vb;
  insert into res values('T4 recent guest traffic: alert still true (guest activity never counts)',
    (eb->>'alert_48h')::boolean and (eb->>'alert_reason') = 'no_staff_login_action_or_data_for_48h',
    'B=' || coalesce((eb->>'alert_48h'),'NULL') || '/' || (eb->>'alert_reason'));
end $$;

-- T5: recent activity in a MIXED table (conversation_messages) blocks definitive true => NULL + reason
do $$
declare vb uuid := 'fb900000-0000-4000-8000-0000000000b1'::uuid;
        vc uuid; r jsonb; eb jsonb;
begin
  insert into conversations(organization_id) values (vb) returning id into vc;
  insert into conversation_messages(organization_id, conversation_id, sender, content)
    values (vb, vc, 'guest', 'اختبار');
  perform fn_platform_activity_refresh(true);
  r := fn_platform_inactive_alerts();
  select e into eb from jsonb_array_elements(r) e where (e->>'id')::uuid = vb;
  insert into res values('T5 recent mixed-table activity: alert NULL with unresolved_writer reason',
    (eb->>'alert_48h') is null and (eb->>'alert_reason') like 'unresolved_writer_activity:%',
    'B=' || coalesce(eb->>'alert_48h','NULL') || '/' || (eb->>'alert_reason'));
end $$;

-- T6: unresolved gate clears once the mixed-table activity ages out of the window
do $$
declare vb uuid := 'fb900000-0000-4000-8000-0000000000b1'::uuid; r jsonb; eb jsonb;
begin
  update conversation_messages set created_at = now() - interval '72 hours' where organization_id = vb;
  update conversations set created_at = now() - interval '72 hours' where organization_id = vb;
  perform fn_platform_activity_refresh(true);
  r := fn_platform_inactive_alerts();
  select e into eb from jsonb_array_elements(r) e where (e->>'id')::uuid = vb;
  insert into res values('T6 mixed activity aged out: alert true again',
    (eb->>'alert_48h')::boolean, 'B=' || coalesce((eb->>'alert_48h'),'NULL') || '/' || (eb->>'alert_reason'));
end $$;

-- T7: recent unproven-writer activity (whatsapp_inbound_messages) also blocks definitive true
do $$
declare vb uuid := 'fb900000-0000-4000-8000-0000000000b1'::uuid; r jsonb; eb jsonb;
begin
  insert into whatsapp_inbound_messages(organization_id, wa_message_id) values (vb, 'wamid.test1');
  perform fn_platform_activity_refresh(true);
  r := fn_platform_inactive_alerts();
  select e into eb from jsonb_array_elements(r) e where (e->>'id')::uuid = vb;
  insert into res values('T7 recent unproven-writer activity: alert NULL with reason',
    (eb->>'alert_48h') is null and (eb->>'alert_reason') like 'unresolved_writer_activity:%whatsapp_inbound%',
    'B=' || coalesce(eb->>'alert_48h','NULL') || '/' || (eb->>'alert_reason'));
  delete from whatsapp_inbound_messages where organization_id = vb;
end $$;

-- T8: staff login resets the verdict
do $$
declare vb uuid := 'fb900000-0000-4000-8000-0000000000b1'::uuid; r jsonb; eb jsonb;
begin
  update auth.users set last_sign_in_at = now()
   where id in (select auth_user_id from staff_profiles where organization_id = vb);
  perform fn_platform_activity_refresh(true);
  r := fn_platform_inactive_alerts();
  select e into eb from jsonb_array_elements(r) e where (e->>'id')::uuid = vb;
  insert into res values('T8 staff login within 48h: alert false',
    not (eb->>'alert_48h')::boolean and (eb->>'alert_reason') = 'staff_activity_within_48h',
    'B=' || coalesce((eb->>'alert_48h'),'NULL') || '/' || (eb->>'alert_reason'));
  update auth.users set last_sign_in_at = now() - interval '72 hours'
   where id in (select auth_user_id from staff_profiles where organization_id = vb);
end $$;

-- T9: staff audited action (actor non-null) resets the verdict
do $$
declare vb uuid := 'fb900000-0000-4000-8000-0000000000b1'::uuid; r jsonb; eb jsonb;
begin
  insert into audit_events(organization_id, actor_id, action)
    values (vb, 'fb930000-0000-4000-8000-0000000000b1', 'checkout');
  perform fn_platform_activity_refresh(true);
  r := fn_platform_inactive_alerts();
  select e into eb from jsonb_array_elements(r) e where (e->>'id')::uuid = vb;
  insert into res values('T9 staff audited action within 48h: alert false',
    not (eb->>'alert_48h')::boolean, 'B=' || coalesce((eb->>'alert_48h'),'NULL') || '/' || (eb->>'alert_reason'));
  perform set_config('session_replication_role','replica',true);
  delete from audit_events where organization_id = vb and action = 'checkout';
  perform set_config('session_replication_role','origin',true);
end $$;

-- T10: staff data creation resets the verdict
do $$
declare vb uuid := 'fb900000-0000-4000-8000-0000000000b1'::uuid; r jsonb; eb jsonb;
begin
  update branches set updated_at = now() where organization_id = vb;
  perform fn_platform_activity_refresh(true);
  r := fn_platform_inactive_alerts();
  select e into eb from jsonb_array_elements(r) e where (e->>'id')::uuid = vb;
  insert into res values('T10 staff data write within 48h: alert false',
    not (eb->>'alert_48h')::boolean, 'B=' || coalesce((eb->>'alert_48h'),'NULL') || '/' || (eb->>'alert_reason'));
  update branches set updated_at = now() - interval '72 hours' where organization_id = vb;
end $$;

-- T11: schema drift => coverage unknown, alert NULL everywhere (fail-closed)
do $$
declare r jsonb; bad int;
begin
  create table public.zz_drift_probe(organization_id uuid, created_at timestamptz default now());
  perform fn_platform_activity_refresh(true);
  r := fn_platform_inactive_alerts();
  select count(*) into bad from jsonb_array_elements(r) e
    where (e->>'coverage') <> 'unknown' or (e->>'alert_48h') is not null
       or (e->>'alert_reason') <> 'schema_drift_unverified_inventory';
  insert into res values('T11 schema drift: coverage unknown, all alerts NULL', bad = 0, 'bad=' || bad);
  drop table public.zz_drift_probe;
end $$;

-- T12: throttle — a second non-forced refresh inside 10 minutes is a no-op
do $$
declare r1 jsonb; r2 jsonb;
begin
  r1 := fn_platform_activity_refresh(true);
  r2 := fn_platform_activity_refresh(false);
  insert into res values('T12 10-minute throttle', (r1->>'ran')::boolean and not (r2->>'ran')::boolean,
    'r1=' || (r1->>'ran') || ' r2=' || (r2->>'ran'));
end $$;

-- T13: fn_platform_hotels carries the additive keys (inactive_48h + inactivity_reason), existing keys intact
do $$
declare r jsonb; eb jsonb;
begin
  perform fn_platform_activity_refresh(true);
  r := fn_platform_hotels();
  select e into eb from jsonb_array_elements(r) e
    where (e->>'id') = 'fb900000-0000-4000-8000-0000000000b1';
  insert into res values('T13 fn_platform_hotels additive keys',
    eb ? 'inactive_48h' and eb ? 'inactivity_reason' and eb ? 'activity_coverage'
    and eb ? 'name_ar' and eb ? 'status' and eb ? 'branches',
    'keys=' || (select string_agg(k, ',') from jsonb_object_keys(eb) k));
end $$;

select case when ok then 'PASS' else 'FAIL' end || ' | ' || name || ' | ' || detail from res order by name;
do $$
declare fails int;
begin
  select count(*) into fails from res where not ok;
  if fails > 0 then raise exception 'platform inactivity v2 tests FAILED: %', fails; end if;
end $$;
rollback;
