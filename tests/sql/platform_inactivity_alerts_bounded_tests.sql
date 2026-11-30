-- 0165 bounded refresh tests (release lead 2026-11-29). Self-contained synthetic tenant, rolled back.
--   T17: a silent org whose probe set includes a table estimated above the large-table bound is NOT swept:
--        the verdict is NULL (unknown) with a large_table_not_probed reason, never a false alarm and never a timeout.
--   T18: if the refresh itself fails, both dashboard functions still return their normal result from the
--        existing snapshots (the dashboard is not broken by the activity refresh).
\set ON_ERROR_STOP on
begin;
create temp table res(name text primary key, ok boolean, detail text);
insert into organizations(id,name_ar,created_at) values ('fb900000-0000-4000-8000-0000000000f1','فندق حد كبير اختبار',now() - interval '72 hours');
insert into branches(id,organization_id,name_ar) values ('fb910000-0000-4000-8000-0000000000f1','fb900000-0000-4000-8000-0000000000f1','فرع و');
insert into auth.users(id,email,email_confirmed_at,created_at,last_sign_in_at) values
  ('fb920000-0000-4000-8000-0000000000f1','inact-f@test.invalid',now(),now(),now() - interval '72 hours');
insert into staff_profiles(id,auth_user_id,organization_id,full_name,email,role) values
  ('fb930000-0000-4000-8000-0000000000f1','fb920000-0000-4000-8000-0000000000f1','fb900000-0000-4000-8000-0000000000f1','مالك و','inact-f@test.invalid','owner');
insert into platform_operators(auth_user_id, full_name) values (md5('auth:op:bounded')::uuid, 'مشغّل حد');
select set_config('request.jwt.claim.sub', md5('auth:op:bounded')::text, true);
select set_config('request.jwt.claims', json_build_object('sub', md5('auth:op:bounded'))::text, true);

do $$
declare vf uuid := 'fb900000-0000-4000-8000-0000000000f1'::uuid; r jsonb; ef jsonb; p record;
begin
  for p in select table_name, column_name from platform_activity_inventory where included loop
    if to_regclass('public.'||p.table_name) is null then continue; end if;
    execute format('update %I set %I = now() - interval ''72 hours'' where organization_id = $1' || case when p.table_name = 'staff_profiles' then ' and not is_system' else '' end, p.table_name, p.column_name) using vf;
  end loop;
  -- 0167 setup: the hidden system staff row is guarded (never updated); a 72h-old hotel has a 72h-old system row, so recreate it with that age (insert is unguarded)
  perform set_config('app.hotel_exit','on',true); delete from staff_profiles where is_system and organization_id = vf; perform set_config('app.hotel_exit','',true);
  insert into staff_profiles(organization_id, full_name, email, role, is_active, is_system, created_at, updated_at) select id, 'sys', 'system-' || id::text || '@operator.invalid', 'owner', false, true, now() - interval '72 hours', now() - interval '72 hours' from organizations where id = vf;
  perform set_config('session_replication_role','replica',true);
  update audit_events set created_at = now() - interval '72 hours' where organization_id = vf;
  perform set_config('session_replication_role','origin',true);
  -- baseline: all tables small, silent org with data -> definitive true
  perform fn_platform_activity_refresh(true);
  select e into ef from jsonb_array_elements(fn_platform_inactive_alerts()) e where (e->>'id')::uuid = vf;
  insert into res values('T17a small tables: silent org with data is definitively true',
    (ef->>'alert_48h') = 'true', coalesce(ef->>'alert_48h','NULL') || '/' || coalesce(ef->>'alert_reason',''));
  -- estimate reservations as large (catalog estimate only; rolled back)
  update pg_class set reltuples = 500000 where oid = 'public.reservations'::regclass;
  perform fn_platform_activity_refresh(true);
  select e into ef from jsonb_array_elements(fn_platform_inactive_alerts()) e where (e->>'id')::uuid = vf;
  insert into res values('T17b large table estimate: verdict NULL with large_table_not_probed, not true',
    (ef->>'alert_48h') is null and (ef->>'alert_reason') like 'unresolved_writer_activity: large_table_not_probed:%',
    coalesce(ef->>'alert_48h','NULL') || '/' || coalesce(ef->>'alert_reason',''));
  -- T17c: never-analyzed stats (reltuples = -1) are not assumed large or small: bounded exact count, small table stays definitive
  update pg_class set reltuples = -1 where oid = 'public.reservations'::regclass;
  perform fn_platform_activity_refresh(true);
  select e into ef from jsonb_array_elements(fn_platform_inactive_alerts()) e where (e->>'id')::uuid = vf;
  insert into res values('T17c unknown stats (reltuples -1): bounded count, small table still definitive true',
    (ef->>'alert_48h') = 'true', coalesce(ef->>'alert_48h','NULL') || '/' || coalesce(ef->>'alert_reason',''));
  -- T17d: unknown stats (-1) on a table that really holds > 200000 rows: bounded count exceeds the cap -> NULL / not probed
  update pg_class set reltuples = 0 where oid = 'public.reservations'::regclass;
  insert into client_errors(organization_id, trace_id, error_code)
    select vf, 'bulk-' || g, 'E' from generate_series(1, 200010) g;
  update pg_class set reltuples = -1 where oid = 'public.client_errors'::regclass;
  perform fn_platform_activity_refresh(true);
  select e into ef from jsonb_array_elements(fn_platform_inactive_alerts()) e where (e->>'id')::uuid = vf;
  insert into res values('T17d unknown stats on a really large table: NULL with large_table_not_probed, not true',
    (ef->>'alert_48h') is null and (ef->>'alert_reason') like '%large_table_not_probed:client_errors.created_at%',
    coalesce(ef->>'alert_48h','NULL') || '/' || coalesce(ef->>'alert_reason',''));
  delete from client_errors where organization_id = vf;
  -- T20: an org with no snapshot row is still listed, as unknown (never silently omitted / never cleared)
  perform fn_platform_activity_refresh(true);
  delete from platform_activity_snapshots where organization_id = vf;
  update platform_activity_meta set refreshed_at = now();
  select e into ef from jsonb_array_elements(fn_platform_inactive_alerts()) e where (e->>'id')::uuid = vf;
  insert into res values('T20 org without snapshot is listed with NULL / no_snapshot_yet',
    ef is not null and (ef->>'alert_48h') is null and (ef->>'alert_reason') = 'no_snapshot_yet',
    coalesce(ef->>'alert_48h','NULL') || '/' || coalesce(ef->>'alert_reason','absent'));
end $$;

do $$
declare vf uuid := 'fb900000-0000-4000-8000-0000000000f1'::uuid; h jsonb; a jsonb;
begin
  perform fn_platform_activity_refresh(true);
  alter table platform_activity_inventory rename to platform_activity_inventory_x;  -- makes the refresh fail
  h := fn_platform_hotels();
  a := fn_platform_inactive_alerts();
  insert into res values('T18 refresh failure: fn_platform_hotels and fn_platform_inactive_alerts still return rows',
    jsonb_typeof(h) = 'array' and exists(select 1 from jsonb_array_elements(h) e where (e->>'id')::uuid = vf)
    and jsonb_typeof(a) = 'array' and exists(select 1 from jsonb_array_elements(a) e where (e->>'id')::uuid = vf),
    'hotels=' || jsonb_array_length(h) || ' alerts=' || jsonb_array_length(a));
end $$;



-- T19: a REAL statement_timeout cancellation inside the refresh (query_canceled is not caught by WHEN OTHERS)
-- is contained; the dashboards still return, with the alert unknown (NULL) and refresh_ok=false, never a stale TRUE.
alter table platform_activity_inventory_x rename to platform_activity_inventory;
create function pg_temp.slow_snap() returns trigger language plpgsql as $f$ begin perform pg_sleep(2); return new; end $f$;
create trigger zz_slow before insert or update on platform_activity_snapshots for each row execute function pg_temp.slow_snap();
alter table platform_activity_snapshots disable trigger zz_slow;
do $$ begin
  update pg_class set reltuples = 0 where oid = 'public.reservations'::regclass;
  perform fn_platform_activity_refresh(true);
  update platform_activity_snapshots set computed_at = now() - interval '2 hours';
  update platform_activity_meta set refreshed_at = now() - interval '1 hour';
end $$;
alter table platform_activity_snapshots enable trigger zz_slow;
set statement_timeout = '400ms';
create temp table t19 as select fn_platform_inactive_alerts() a;
set statement_timeout = 0;
alter table platform_activity_snapshots disable trigger zz_slow;
do $$ begin
  update platform_activity_snapshots set computed_at = now() - interval '2 hours';
  update platform_activity_meta set refreshed_at = now() - interval '1 hour';
end $$;
alter table platform_activity_snapshots enable trigger zz_slow;
set statement_timeout = '400ms';
create temp table t19h as select fn_platform_hotels() h;
set statement_timeout = 0;
do $$
declare vf uuid := 'fb900000-0000-4000-8000-0000000000f1'::uuid; ef jsonb; hf jsonb; ta jsonb; th jsonb;
begin
  select a into ta from t19; select h into th from t19h;
  select e into ef from jsonb_array_elements(ta) e where (e->>'id')::uuid = vf;
  select e into hf from jsonb_array_elements(th) e where (e->>'id')::uuid = vf;
  insert into res values('T19a statement_timeout cancel in refresh: alerts returns, alert_48h NULL (not stale true), refresh_ok=false',
    (ef->>'alert_48h') is null and (ef->>'refresh_ok') = 'false' and (ef->>'alert_reason') = 'snapshot_stale_refresh_unavailable',
    coalesce(ef->>'alert_48h','NULL') || '/' || coalesce(ef->>'alert_reason',''));
  insert into res values('T19b same for fn_platform_hotels: inactive_48h NULL, activity_refresh_ok=false',
    (hf->>'inactive_48h') is null and (hf->>'activity_refresh_ok') = 'false' and (hf->>'inactivity_reason') = 'snapshot_stale_refresh_unavailable',
    coalesce(hf->>'inactive_48h','NULL') || '/' || coalesce(hf->>'inactivity_reason',''));
end $$;
-- T21: the 48h alert includes registration-only / never-filled accounts (window measured from registration when there is no activity).
--   a) registered 72h ago, no branch, no data, no login, no staff action: TRUE (not a silent "no data yet" false)
--   b) registered 72h ago with only the auto-created first branch: TRUE
--   c) registered 1h ago, nothing yet: false (inside the 48h window)
insert into organizations(id,name_ar,created_at) values
  ('fb900000-0000-4000-8000-0000000000e1','فارغ تمامًا',now() - interval '72 hours'),
  ('fb900000-0000-4000-8000-0000000000e2','فرع تلقائي فقط',now() - interval '72 hours'),
  ('fb900000-0000-4000-8000-0000000000e3','مسجّل حديثًا',now() - interval '1 hour');
insert into branches(id,organization_id,name_ar,created_at,updated_at) values
  ('fb910000-0000-4000-8000-0000000000e2','fb900000-0000-4000-8000-0000000000e2','فرع',now() - interval '72 hours',now() - interval '72 hours');
drop trigger if exists zz_slow on platform_activity_snapshots;
do $$ declare p record; o uuid;
begin
  -- org-creation seed rows (alert_rules, system_settings, ...) carry now(); age them to the registration time
  foreach o in array array['fb900000-0000-4000-8000-0000000000e1','fb900000-0000-4000-8000-0000000000e2']::uuid[] loop
    for p in select table_name, column_name from platform_activity_inventory where included loop
      if to_regclass('public.'||p.table_name) is null then continue; end if;
      execute format('update %I set %I = now() - interval ''72 hours'' where organization_id = $1' || case when p.table_name = 'staff_profiles' then ' and not is_system' else '' end, p.table_name, p.column_name) using o;
    end loop;
    -- 0167 setup: the hidden system staff row is guarded (never updated); a 72h-old hotel has a 72h-old system row, so recreate it with that age (insert is unguarded)
    perform set_config('app.hotel_exit','on',true); delete from staff_profiles where is_system and organization_id = o; perform set_config('app.hotel_exit','',true);
    insert into staff_profiles(organization_id, full_name, email, role, is_active, is_system, created_at, updated_at) select id, 'sys', 'system-' || id::text || '@operator.invalid', 'owner', false, true, now() - interval '72 hours', now() - interval '72 hours' from organizations where id = o;
  end loop;
  perform set_config('session_replication_role','replica',true);
  update audit_events set created_at = now() - interval '72 hours' where organization_id in ('fb900000-0000-4000-8000-0000000000e1','fb900000-0000-4000-8000-0000000000e2');
  perform set_config('session_replication_role','origin',true);
end $$;
do $$
declare a jsonb; h jsonb; e1 jsonb; e2 jsonb; e3 jsonb; h1 jsonb;
begin
  perform fn_platform_activity_refresh(true);
  a := fn_platform_inactive_alerts(); h := fn_platform_hotels();
  select e into e1 from jsonb_array_elements(a) e where (e->>'id') = 'fb900000-0000-4000-8000-0000000000e1';
  select e into e2 from jsonb_array_elements(a) e where (e->>'id') = 'fb900000-0000-4000-8000-0000000000e2';
  select e into e3 from jsonb_array_elements(a) e where (e->>'id') = 'fb900000-0000-4000-8000-0000000000e3';
  select e into h1 from jsonb_array_elements(h) e where (e->>'id') = 'fb900000-0000-4000-8000-0000000000e1';
  insert into res values('T21a registered 72h ago, empty (no branch, no data): TRUE',
    (e1->>'alert_48h') = 'true', coalesce(e1->>'alert_48h','NULL')||'/'||coalesce(e1->>'alert_reason','absent'));
  insert into res values('T21b registered 72h ago, only the auto branch: TRUE',
    (e2->>'alert_48h') = 'true', coalesce(e2->>'alert_48h','NULL')||'/'||coalesce(e2->>'alert_reason','absent'));
  insert into res values('T21c registered 1h ago: false (inside the 48h window; its seed rows are also recent)',
    (e3->>'alert_48h') = 'false', coalesce(e3->>'alert_48h','NULL')||'/'||coalesce(e3->>'alert_reason','absent'));
  insert into res values('T21d fn_platform_hotels agrees for the empty org: inactive_48h TRUE',
    (h1->>'inactive_48h') = 'true', coalesce(h1->>'inactive_48h','NULL')||'/'||coalesce(h1->>'inactivity_reason','absent'));
end $$;

-- T22: an exited hotel (tombstone: exited_at set, no staff) is not a customer to chase: false / hotel_exited; a suspended silent hotel still alerts.
insert into organizations(id,name_ar,created_at,exited_at) values
  ('fb900000-0000-4000-8000-0000000000e4','منسحب',now() - interval '72 hours', now() - interval '60 hours');
insert into organizations(id,name_ar,created_at,platform_status,platform_status_reason,platform_status_changed_at) values
  ('fb900000-0000-4000-8000-0000000000e5','موقوف',now() - interval '72 hours','suspended','اختبار الإيقاف', now() - interval '60 hours');
do $$ declare p record; o uuid; a jsonb; h jsonb; x4 jsonb; x5 jsonb; hx jsonb;
begin
  foreach o in array array['fb900000-0000-4000-8000-0000000000e4','fb900000-0000-4000-8000-0000000000e5']::uuid[] loop
    for p in select table_name, column_name from platform_activity_inventory where included loop
      if to_regclass('public.'||p.table_name) is null then continue; end if;
      execute format('update %I set %I = now() - interval ''72 hours'' where organization_id = $1' || case when p.table_name = 'staff_profiles' then ' and not is_system' else '' end, p.table_name, p.column_name) using o;
    end loop;
    -- 0167 setup: the hidden system staff row is guarded (never updated); a 72h-old hotel has a 72h-old system row, so recreate it with that age (insert is unguarded)
    perform set_config('app.hotel_exit','on',true); delete from staff_profiles where is_system and organization_id = o; perform set_config('app.hotel_exit','',true);
    insert into staff_profiles(organization_id, full_name, email, role, is_active, is_system, created_at, updated_at) select id, 'sys', 'system-' || id::text || '@operator.invalid', 'owner', false, true, now() - interval '72 hours', now() - interval '72 hours' from organizations where id = o;
  end loop;
  perform fn_platform_activity_refresh(true);
  a := fn_platform_inactive_alerts(); h := fn_platform_hotels();
  select e into x4 from jsonb_array_elements(a) e where (e->>'id') = 'fb900000-0000-4000-8000-0000000000e4';
  select e into x5 from jsonb_array_elements(a) e where (e->>'id') = 'fb900000-0000-4000-8000-0000000000e5';
  select e into hx from jsonb_array_elements(h) e where (e->>'id') = 'fb900000-0000-4000-8000-0000000000e4';
  insert into res values('T22a exited tombstone: false / hotel_exited (alerts and hotels)',
    (x4->>'alert_48h') = 'false' and (x4->>'alert_reason') = 'hotel_exited' and (hx->>'inactive_48h') = 'false' and (hx->>'inactivity_reason') = 'hotel_exited',
    coalesce(x4->>'alert_48h','NULL')||'/'||coalesce(x4->>'alert_reason','absent'));
  insert into res values('T22b suspended silent hotel still alerts TRUE (status is shown separately)',
    (x5->>'alert_48h') = 'true', coalesce(x5->>'alert_48h','NULL')||'/'||coalesce(x5->>'alert_reason','absent'));
end $$;

select case when ok then 'PASS' else 'FAIL' end || ' | ' || name || ' | ' || detail from res order by name;
do $$ declare fails int; begin select count(*) into fails from res where not ok;
  if fails > 0 then raise exception 'platform inactivity bounded tests FAILED: %', fails; end if; end $$;
rollback;
