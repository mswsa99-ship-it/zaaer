-- 0169 dormant-account report tests. Self-contained synthetic tenants, rolled back.
-- Convention: PASS|/FAIL| rows + fail-loud end check. Registration-transaction semantics are
-- emulated exactly: the registration branch and the settings seeds carry the org's created_at.
\set ON_ERROR_STOP on
begin;

create temp table res(name text primary key, ok boolean, detail text);

-- orgs: A candidate / B over10 / C login / D reservation / E old / F financial / G 2nd branch /
-- H young / I activity-only / J full / K 48h-scope check
insert into organizations(id,name_ar) values
  ('fc000000-0000-4000-8000-0000000000a1','فندق أ'),('fc000000-0000-4000-8000-0000000000b1','فندق ب'),
  ('fc000000-0000-4000-8000-0000000000c1','فندق ج'),('fc000000-0000-4000-8000-0000000000d1','فندق د'),
  ('fc000000-0000-4000-8000-0000000000e1','فندق هـ'),('fc000000-0000-4000-8000-0000000000f1','فندق و'),
  ('fc000000-0000-4000-8000-000000000001','فندق ز'),('fc000000-0000-4000-8000-0000000000a2','فندق ح'),
  ('fc000000-0000-4000-8000-0000000000b2','فندق ط'),('fc000000-0000-4000-8000-0000000000c2','فندق ي'),
  ('fc000000-0000-4000-8000-0000000000d2','فندق ك');
update organizations set created_at = '2026-11-25T12:00:00+03:00'
 where id in ('fc000000-0000-4000-8000-0000000000a1','fc000000-0000-4000-8000-0000000000b1',
              'fc000000-0000-4000-8000-0000000000c1','fc000000-0000-4000-8000-0000000000d1',
              'fc000000-0000-4000-8000-0000000000f1','fc000000-0000-4000-8000-000000000001',
              'fc000000-0000-4000-8000-0000000000b2','fc000000-0000-4000-8000-0000000000c2');
update organizations set created_at = '2026-11-20T12:00:00+03:00' where id = 'fc000000-0000-4000-8000-0000000000e1';
update organizations set created_at = '2026-12-25T12:00:00+03:00' where id = 'fc000000-0000-4000-8000-0000000000a2';
update organizations set created_at = now() - interval '72 hours' where id = 'fc000000-0000-4000-8000-0000000000d2';

-- registration branches: created_at = org created_at (same-transaction seed, 0098 semantics)
insert into branches(id,organization_id,name_ar,created_at)
  select ('fc110000-0000-4000-8000-00000000' || right(o.id::text,4))::uuid, o.id, 'الفرع الأول', o.created_at
    from organizations o where o.id::text like 'fc000000%';

-- owners (never logged in by default; created_at matches registration)
insert into auth.users(id,email,email_confirmed_at,created_at,last_sign_in_at)
  select ('fc220000-0000-4000-8000-00000000' || right(o.id::text,4))::uuid,
         'owner-' || right(o.id::text,4) || '@test.invalid', now(), o.created_at, null
    from organizations o where o.id::text like 'fc000000%';
insert into staff_profiles(id,auth_user_id,organization_id,full_name,email,role,created_at)
  select ('fc330000-0000-4000-8000-00000000' || right(o.id::text,4))::uuid,
         ('fc220000-0000-4000-8000-00000000' || right(o.id::text,4))::uuid,
         o.id, 'المالك', 'owner-' || right(o.id::text,4) || '@test.invalid', 'owner', o.created_at
    from organizations o where o.id::text like 'fc000000%';

-- backdate every seeded settings row to registration time (seeds share the org transaction)
do $$
declare p record; o record;
begin
  for o in select id, created_at from organizations where id::text like 'fc000000%' loop
    for p in select table_name, column_name from platform_activity_inventory where included loop
      if to_regclass('public.'||p.table_name) is null then continue; end if;
      execute format('update %I set %I = $1 where organization_id = $2 and %I > $1' || case when p.table_name = 'staff_profiles' then ' and not is_system' else '' end,
                     p.table_name, p.column_name, p.column_name) using o.created_at, o.id;
    end loop;
    -- 0167 test-setup adaptation (not an assertion change): the hidden system staff row is guarded against updates, so it is recreated with the org's age
    perform set_config('app.hotel_exit','on',true); delete from staff_profiles where is_system and organization_id = o.id; perform set_config('app.hotel_exit','',true);
    insert into staff_profiles(organization_id, full_name, email, role, is_active, is_system, created_at, updated_at) values (o.id, 'sys', 'system-' || o.id::text || '@operator.invalid', 'owner', false, true, o.created_at, o.created_at);
  end loop;
end $$;

-- per-org activity (all 35 days ago: post-registration, but outside the 30-day window)
-- B: one unit type (step 3) -> 20%
insert into room_categories(organization_id,branch_id,name_ar,created_at) values
  ('fc000000-0000-4000-8000-0000000000b1','fc110000-0000-4000-8000-0000000000b1','غرفة', '2026-11-27T12:00:00+03:00');
-- C: login 5 days ago (counter reset by login)
update auth.users set last_sign_in_at = '2026-12-20T12:00:00+03:00' where id = 'fc220000-0000-4000-8000-0000000000c1';
-- D: a reservation (approved exclusion)
insert into reservations(organization_id,branch_id,check_in,check_out,created_at) values
  ('fc000000-0000-4000-8000-0000000000d1','fc110000-0000-4000-8000-0000000000d1', current_date, current_date + 1, '2026-11-27T12:00:00+03:00');
-- F: financial data (expense voucher)
insert into expense_categories(id,organization_id,name) values
  ('fc440000-0000-4000-8000-0000000000f1','fc000000-0000-4000-8000-0000000000f1','مصروف');
insert into expense_vouchers(organization_id,branch_id,number,account_id,category_id,amount_halalas,description,created_at)
  select 'fc000000-0000-4000-8000-0000000000f1','fc110000-0000-4000-8000-0000000000f1','EV-1',
   ca.id,'fc440000-0000-4000-8000-0000000000f1',1000,'مصروف', '2026-11-27T12:00:00+03:00'
  from cash_accounts ca where ca.branch_id = 'fc110000-0000-4000-8000-0000000000f1' and ca.kind = 'cash_box' limit 1;
-- G: second branch AFTER registration (step 2, M1 mapping) -> 20%
insert into branches(organization_id,name_ar,created_at) values
  ('fc000000-0000-4000-8000-000000000001','الفرع الثاني', '2026-11-26T12:00:00+03:00');
-- I: post-registration activity that is NOT a completion step (alert rule touched 35 days ago)
update alert_rules set updated_at = '2026-11-27T12:00:00+03:00' where organization_id = 'fc000000-0000-4000-8000-0000000000b2';
-- J: every remaining step -> 100%
do $$
declare o uuid := 'fc000000-0000-4000-8000-0000000000c2'; b uuid := 'fc110000-0000-4000-8000-0000000000c2';
        cat uuid := 'fc660000-0000-4000-8000-0000000000c2'; t timestamptz := '2026-11-27T12:00:00+03:00';
begin
  insert into branches(organization_id,name_ar,created_at) values (o,'الفرع الثاني',t);
  insert into room_categories(id,organization_id,branch_id,name_ar,created_at) values (cat,o,b,'غرفة',t);
  insert into rooms(organization_id,branch_id,category_id,room_number,created_at) values (o,b,cat,'101',t);
  insert into property_policies(organization_id,branch_id,topic,title,content_ar,created_at) values (o,b,'checkin','ت','ت',t);
  insert into facilities(organization_id,branch_id,name,created_at) values (o,b,'مواقف',t);
  insert into task_types(organization_id,branch_id,name,created_at) values (o,b,'نظافة',t);
  insert into service_definitions(organization_id,branch_id,name_ar,created_at) values (o,b,'غسيل',t);
  insert into rate_calendar(organization_id,branch_id,category_id,night,price_halalas,created_at,updated_at) values (o,b,cat,current_date,10000,t,t);
  insert into staff_profiles(organization_id,full_name,email,role,created_at) values (o,'موظف','staff-j@test.invalid','manager',t);
end $$;

-- cap every fixture activity timestamp at the orgs' intended last-activity moment
-- (updated_at columns carry real now() on insert and would read as recent data)
do $$
declare p record; o uuid;
begin
  foreach o in array array['fc000000-0000-4000-8000-0000000000b1','fc000000-0000-4000-8000-0000000000d1',
                           'fc000000-0000-4000-8000-0000000000f1','fc000000-0000-4000-8000-000000000001',
                           'fc000000-0000-4000-8000-0000000000b2','fc000000-0000-4000-8000-0000000000c2']::uuid[] loop
    for p in select table_name, column_name from platform_activity_inventory where included loop
      if to_regclass('public.'||p.table_name) is null then continue; end if;
      execute format('update %I set %I = $1 where organization_id = $2 and %I > $1',
                     p.table_name, p.column_name, p.column_name) using '2026-11-27T12:00:00+03:00'::timestamptz, o;
    end loop;
  end loop;
end $$;

insert into platform_operators(auth_user_id, full_name) values
  (md5('auth:op:dorm')::uuid, 'مشغّل اختبار');
select set_config('request.jwt.claim.sub', md5('auth:op:dorm')::text, true);
select set_config('request.jwt.claims', json_build_object('sub', md5('auth:op:dorm'))::text, true);

create temp table rep as
  select (e->>'id')::uuid as id, e from jsonb_array_elements(fn_platform_dormancy_report('2026-12-30T00:00:00+03:00', '2026-11-24T10:28:02+03:00')) e;  -- boundary value is a test input, not a policy claim

insert into res
  select 'T01 ' || name, ok, coalesce(detail,'') from (values
    ('A seed-only 40d: dormant_review_alert, 10%, registration basis',
      (select (r.e->>'verdict') = 'dormant_review_alert' and (r.e->>'completion_pct') = '10'
              and (r.e->>'counter_basis') = 'registration'
              and (r.e->'steps'->>'s02_active_branch') = 'false'
              and (r.e->'verdict_reasons'->>3) like 'ALERT ONLY%'
         from rep r where r.id = 'fc000000-0000-4000-8000-0000000000a1'),
      (select 'A=' || (r.e->>'verdict') || '/' || (r.e->>'completion_pct') from rep r where r.id = 'fc000000-0000-4000-8000-0000000000a1')),
    ('B unit-type 35d ago: alert_only_over_10pct, 20%',
      (select (r.e->>'verdict') = 'alert_only_over_10pct' and (r.e->>'completion_pct') = '20'
         from rep r where r.id = 'fc000000-0000-4000-8000-0000000000b1'),
      (select 'B=' || (r.e->>'verdict') || '/' || (r.e->>'completion_pct') from rep r where r.id = 'fc000000-0000-4000-8000-0000000000b1')),
    ('C login 5d ago: active_within_30d, basis login',
      (select (r.e->>'verdict') = 'active_within_30d' and (r.e->>'counter_basis') = 'login'
         from rep r where r.id = 'fc000000-0000-4000-8000-0000000000c1'),
      (select 'C=' || (r.e->>'verdict') from rep r where r.id = 'fc000000-0000-4000-8000-0000000000c1')),
    ('D reservation: exempt_reservations',
      (select (r.e->>'verdict') = 'exempt_reservations' and (r.e->>'has_reservations') = 'true'
         from rep r where r.id = 'fc000000-0000-4000-8000-0000000000d1'),
      (select 'D=' || (r.e->>'verdict') from rep r where r.id = 'fc000000-0000-4000-8000-0000000000d1')),
    ('E pre-approval account: exempt_old_account',
      (select (r.e->>'verdict') = 'exempt_old_account'
         from rep r where r.id = 'fc000000-0000-4000-8000-0000000000e1'),
      (select 'E=' || (r.e->>'verdict') from rep r where r.id = 'fc000000-0000-4000-8000-0000000000e1')),
    ('F expense voucher: exempt_financial',
      (select (r.e->>'verdict') = 'exempt_financial' and (r.e->>'has_financial') = 'true'
         from rep r where r.id = 'fc000000-0000-4000-8000-0000000000f1'),
      (select 'F=' || (r.e->>'verdict') from rep r where r.id = 'fc000000-0000-4000-8000-0000000000f1')),
    ('G second branch post-registration: step2 true, 20%, alert_only',
      (select (r.e->>'verdict') = 'alert_only_over_10pct' and (r.e->>'completion_pct') = '20'
              and (r.e->'steps'->>'s02_active_branch') = 'true'
         from rep r where r.id = 'fc000000-0000-4000-8000-000000000001'),
      (select 'G=' || (r.e->>'verdict') || '/' || (r.e->>'completion_pct') from rep r where r.id = 'fc000000-0000-4000-8000-000000000001')),
    ('H registered 5d before as-of: active_within_30d',
      (select (r.e->>'verdict') = 'active_within_30d'
         from rep r where r.id = 'fc000000-0000-4000-8000-0000000000a2'),
      (select 'H=' || (r.e->>'verdict') from rep r where r.id = 'fc000000-0000-4000-8000-0000000000a2')),
    ('I non-step activity 35d ago: exempt_activity, still 10%',
      (select (r.e->>'verdict') = 'exempt_activity' and (r.e->>'completion_pct') = '10'
              and (r.e->>'has_staff_activity_ever') = 'true'
         from rep r where r.id = 'fc000000-0000-4000-8000-0000000000b2'),
      (select 'I=' || (r.e->>'verdict') || '/' || (r.e->>'completion_pct') from rep r where r.id = 'fc000000-0000-4000-8000-0000000000b2')),
    ('J all steps: 100%, alert_only',
      (select (r.e->>'verdict') = 'alert_only_over_10pct' and (r.e->>'completion_pct') = '100'
         from rep r where r.id = 'fc000000-0000-4000-8000-0000000000c2'),
      (select 'J=' || (r.e->>'verdict') || '/' || (r.e->>'completion_pct') from rep r where r.id = 'fc000000-0000-4000-8000-0000000000c2'))
  ) t(name, ok, detail);

-- K: 48h scope decision 11-29 17:39:19 "يشمله التنبيه" against the APPLIED 0165 code on this tree:
-- a registered-empty org (72h, seed only, no login) must get alert_48h TRUE, and must NOT be a
-- deletion candidate yet (3 days < 30).
do $$
declare r jsonb; eb jsonb; rk jsonb;
begin
  perform fn_platform_activity_refresh(true);
  r := fn_platform_inactive_alerts();
  select e into eb from jsonb_array_elements(r) e
   where (e->>'id')::uuid = 'fc000000-0000-4000-8000-0000000000d2';
  select e into rk from jsonb_array_elements(fn_platform_dormancy_report(now())) e
   where (e->>'id')::uuid = 'fc000000-0000-4000-8000-0000000000d2';
  insert into res values('K 48h alert includes registered-empty org (17:39 decision); 30d not yet due',
    (eb->>'alert_48h')::boolean
      and (eb->>'alert_reason') = 'no_staff_login_action_or_data_for_48h'
      and (rk->>'verdict') = 'active_within_30d',
    'K 48h=' || coalesce(eb->>'alert_48h','NULL') || '/' || coalesce(eb->>'alert_reason','NULL')
      || ' dorm=' || (rk->>'verdict'));
end $$;

-- L: operator-only guard
do $$
declare ok boolean := false;
begin
  perform set_config('request.jwt.claim.sub', md5('auth:notop:dorm')::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', md5('auth:notop:dorm'))::text, true);
  begin
    perform fn_platform_dormancy_report(now());
  exception when insufficient_privilege then ok := true; when others then ok := true;
  end;
  insert into res values('L non-operator caller is rejected', ok, 'raised=' || ok);
  perform set_config('request.jwt.claim.sub', md5('auth:op:dorm')::text, true);
  perform set_config('request.jwt.claims', json_build_object('sub', md5('auth:op:dorm'))::text, true);
end $$;

-- M: schema drift (rooms missing) -> every verdict unknown, never a candidate
do $$
declare n int;
begin
  alter table rooms rename to rooms_drift_x;
  select count(*) into n from jsonb_array_elements(fn_platform_dormancy_report(now())) e
   where (e->>'verdict') like 'unknown:missing_table:rooms%';
  insert into res values('M missing step table forces unknown verdicts fleet-wide',
    n = (select count(*) from organizations),
    'unknown_rows=' || n || ' orgs=' || (select count(*) from organizations));
  alter table rooms_drift_x rename to rooms;
end $$;

-- T02 (REWRITTEN for the 06:14:03 decision; the old spec 'no boundary: zero deletion candidates' belonged to a deletion model that no longer exists):
-- with no old-account boundary supplied the report never invents a cutoff: old status stays 'unknown', A and E are still SHOWN for operator review as alerts,
-- and no verdict anywhere is an exemption decision made by the system; with a boundary E is exempt_old_account (see T01 E).
insert into res
  select 'T02 no boundary supplied: old status stays unknown (no invented cutoff); empty accounts are shown as review alerts, nothing executes',
         (select e->>'verdict' from jsonb_array_elements(fn_platform_dormancy_report('2026-12-30T00:00:00+03:00')) e where (e->>'id')::uuid = 'fc000000-0000-4000-8000-0000000000a1') = 'dormant_review_alert'
         and (select e->>'old_account_status' from jsonb_array_elements(fn_platform_dormancy_report('2026-12-30T00:00:00+03:00')) e where (e->>'id')::uuid = 'fc000000-0000-4000-8000-0000000000a1') = 'unknown'
         and not exists(select 1 from jsonb_array_elements(fn_platform_dormancy_report('2026-12-30T00:00:00+03:00')) e where e->>'verdict' like 'deletion%')
         and (select e->>'verdict' from jsonb_array_elements(fn_platform_dormancy_report('2026-12-30T00:00:00+03:00')) e where (e->>'id')::uuid = 'fc000000-0000-4000-8000-0000000000d1') like 'exempt_%',
         coalesce((select string_agg(distinct e->>'verdict', ',') from jsonb_array_elements(fn_platform_dormancy_report('2026-12-30T00:00:00+03:00')) e), '');

-- T03 fixture + test: an older INACTIVE auth-less placeholder owner row must lose to the real owner
insert into staff_profiles(id,auth_user_id,organization_id,full_name,email,role,is_active,created_at)
  values ('fc330000-0000-4000-8000-0000000000aa', null, 'fc000000-0000-4000-8000-0000000000a1',
          'مالك وهمي', 'ghost@test.invalid', 'owner', false, '2026-11-25T11:00:00+03:00');
insert into res
  select 'T03 owner identity: active auth-linked owner wins over older inactive placeholder',
         (select e->>'owner_email' from jsonb_array_elements(fn_platform_dormancy_report('2026-12-30T00:00:00+03:00', '2026-11-24T10:28:02+03:00')) e
          where (e->>'id')::uuid = 'fc000000-0000-4000-8000-0000000000a1') = 'owner-00a1@test.invalid',
         coalesce((select 'picked=' || (e->>'owner_email') from jsonb_array_elements(fn_platform_dormancy_report('2026-12-30T00:00:00+03:00', '2026-11-24T10:28:02+03:00')) e
                   where (e->>'id')::uuid = 'fc000000-0000-4000-8000-0000000000a1'), 'none');

-- T04 real registration path (0098): robust proof of the M1 seed-branch mapping
insert into auth.users(id,email,email_confirmed_at,created_at,last_sign_in_at)
  values (md5('auth:owner:dorm')::uuid, 'real-owner@test.invalid', now(), now(), null);
select set_config('request.jwt.claim.sub', md5('auth:owner:dorm')::text, true);
select set_config('request.jwt.claims', json_build_object('sub', md5('auth:owner:dorm'))::text, true);
create temp table reg as select fn_owner_create_hotel('{"name_ar":"فندق التسجيل","branch_name":"الفرع الأول","full_name":"مالك حقيقي","slug":"reg-dorm-test"}'::jsonb) as out;
-- back to operator identity for the report call
select set_config('request.jwt.claim.sub', md5('auth:op:dorm')::text, true);
select set_config('request.jwt.claims', json_build_object('sub', md5('auth:op:dorm'))::text, true);
insert into res
  select 'T04 real registration: org and seed branch share created_at; step2 false; real owner picked',
         (select (r.out->>'ok')::boolean from reg r)
         and (select b.created_at = o.created_at
                from branches b join organizations o on o.id = b.organization_id
               where o.id = (select (r.out->>'id')::uuid from reg r))
         and (select (e->'steps'->>'s02_active_branch') = 'false'
                and e->>'owner_email' = 'real-owner@test.invalid'
                and e->>'verdict' = 'active_within_30d'
                from jsonb_array_elements(fn_platform_dormancy_report('2026-12-30T00:00:00+03:00', '2026-11-24T10:28:02+03:00')) e
               where (e->>'id')::uuid = (select (r.out->>'id')::uuid from reg r)),
         coalesce((select 'reg=' || (r.out)::text from reg r), 'no-row');

select case when ok then 'PASS' else 'FAIL' end || ' | ' || name || ' | ' || detail from res order by name;
do $$
declare fails int;
begin
  select count(*) into fails from res where not ok;
  if fails > 0 then raise exception 'dormant account report tests FAILED: %', fails; end if;
end $$;
rollback;
