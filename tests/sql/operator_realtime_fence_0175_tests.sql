\set ON_ERROR_STOP on
begin;
create temp table rf_res(name text,ok boolean);
grant all on rf_res to public;
insert into platform_operators(auth_user_id,full_name,is_active) values('17500000-0000-0000-0000-000000000001','rt operator',true);
insert into organizations(id,name_ar) values('17500000-0000-0000-0000-000000000002','synthetic rt fence');
select set_config('request.jwt.claim.sub','17500000-0000-0000-0000-000000000001',true),set_config('request.jwt.claims','{"sub":"17500000-0000-0000-0000-000000000001"}',true),set_config('request.headers','',true);
set local role authenticated;
select fn_operator_realtime_enter('17500000-0000-0000-0000-000000000002');
insert into rf_res select 'RF1 entry grants exactly selected realtime hotel',array(select fn_rt_operator_orgs())=array['17500000-0000-0000-0000-000000000002'::uuid];
reset role;
insert into rf_res select 'RF7 realtime entry alone writes entry audit',exists(select 1 from platform_events where actor_user_id='17500000-0000-0000-0000-000000000001' and organization_id='17500000-0000-0000-0000-000000000002' and action='operator.hotel_enter');
set local role authenticated;
select fn_operator_realtime_leave('17500000-0000-0000-0000-000000000002');
insert into rf_res select 'RF2 leave revokes realtime hotel',not exists(select fn_rt_operator_orgs());
select fn_operator_realtime_enter('17500000-0000-0000-0000-000000000002');
reset role;
update platform_operators set is_active=false where auth_user_id='17500000-0000-0000-0000-000000000001';
set local role authenticated;
insert into rf_res select 'RF3 deactivated operator gets nothing',not exists(select fn_rt_operator_orgs());
reset role;
update platform_operators set is_active=true where auth_user_id='17500000-0000-0000-0000-000000000001';
update organizations set exited_at=now() where id='17500000-0000-0000-0000-000000000002';
set local role authenticated;
insert into rf_res select 'RF4 exited hotel gets no realtime',not exists(select fn_rt_operator_orgs());
reset role;
update organizations set exited_at=null where id='17500000-0000-0000-0000-000000000002';
insert into auth.sessions(id,user_id,not_after) values('17500000-0000-0000-0000-000000000003','17500000-0000-0000-0000-000000000001',now()-interval '1 minute');
select set_config('request.jwt.claims','{"sub":"17500000-0000-0000-0000-000000000001","session_id":"17500000-0000-0000-0000-000000000003"}',true);
set local role authenticated;
insert into rf_res select 'RF5 ended session gets no realtime',not exists(select fn_rt_operator_orgs());
select set_config('request.jwt.claims','{"sub":"17500000-0000-0000-0000-000000000001"}',true),set_config('request.headers','{}',true);
insert into rf_res select 'RF6 REST headers prevent realtime exception',not exists(select fn_rt_operator_orgs());
reset role;
select set_config('request.headers','',true);
update platform_operator_realtime_entries set entered_at=now()-interval '11 hours';
set local role authenticated;
insert into rf_res select 'RF8a eleven hour entry remains visible',array(select fn_rt_operator_orgs())=array['17500000-0000-0000-0000-000000000002'::uuid];
reset role;
update platform_operator_realtime_entries set entered_at=now()-interval '13 hours';
set local role authenticated;
insert into rf_res select 'RF8 stale entry expires',not exists(select fn_rt_operator_orgs());
select fn_operator_realtime_enter('17500000-0000-0000-0000-000000000002');
reset role;
insert into rf_res select 'RF9a entry open immediately before session termination',exists(select 1 from platform_operator_realtime_entries where operator_user_id='17500000-0000-0000-0000-000000000001' and left_at is null);
select fn_end_sessions('17500000-0000-0000-0000-000000000001');
insert into rf_res select 'RF9 ending sessions closes every realtime entry',not exists(select 1 from platform_operator_realtime_entries where operator_user_id='17500000-0000-0000-0000-000000000001' and left_at is null);
set local role authenticated;
select fn_operator_realtime_enter('17500000-0000-0000-0000-000000000002');
insert into rf_res select 'RF11a first operator reopened before second operator enters',array(select fn_rt_operator_orgs())=array['17500000-0000-0000-0000-000000000002'::uuid];
reset role;
insert into platform_operators(auth_user_id,full_name) values('17500000-0000-0000-0000-000000000004','second operator');
insert into organizations(id,name_ar) values('17500000-0000-0000-0000-000000000005','second hotel');
select set_config('request.jwt.claim.sub','17500000-0000-0000-0000-000000000004',true),set_config('request.jwt.claims','{"sub":"17500000-0000-0000-0000-000000000004"}',true);
set local role authenticated;
select fn_operator_realtime_enter('17500000-0000-0000-0000-000000000005');
insert into rf_res select 'RF10 second operator sees only second hotel',array(select fn_rt_operator_orgs())=array['17500000-0000-0000-0000-000000000005'::uuid];
select set_config('request.jwt.claim.sub','17500000-0000-0000-0000-000000000001',true),set_config('request.jwt.claims','{"sub":"17500000-0000-0000-0000-000000000001"}',true);
insert into rf_res select 'RF11 second operator does not affect first open entry',array(select fn_rt_operator_orgs())=array['17500000-0000-0000-0000-000000000002'::uuid];
-- A fixture ordinary owner, never a platform operator.
reset role;
insert into staff_profiles(id,auth_user_id,organization_id,full_name,email,role,is_active)
values('17500000-0000-0000-0000-000000000010','17500000-0000-0000-0000-000000000011','17500000-0000-0000-0000-000000000005','ordinary owner','rf-owner@test.local','owner',true);
reset role;
select set_config('request.jwt.claim.sub','17500000-0000-0000-0000-000000000011',true),set_config('request.jwt.claims','{}',true);
set local role authenticated;
insert into rf_res select 'RF13 ordinary owner fixture is authenticated hotel owner',current_setting('request.jwt.claim.sub')='17500000-0000-0000-0000-000000000011' and fn_current_role()='owner';
do $$ declare q text; begin
 foreach q in array array[
  'select fn_operator_realtime_enter(''17500000-0000-0000-0000-000000000002'')',
  'select fn_platform_staff_email_set(''17500000-0000-0000-0000-000000000099'',''no@test.local'')',
  'select fn_platform_staff_email_pending(''17500000-0000-0000-0000-000000000099'')',
  'select fn_platform_staff_email_synced(''17500000-0000-0000-0000-000000000099'')',
  'select fn_platform_staff_email_repair_begin(''17500000-0000-0000-0000-000000000099'',true)',
  'select fn_platform_reveal_guest(''17500000-0000-0000-0000-000000000099'')'
 ] loop
  begin execute q; insert into rf_res values ('RF12 ordinary hotel user refused: '||q,false);
  exception when insufficient_privilege then insert into rf_res values ('RF12 ordinary hotel user refused: '||q,true);end;
 end loop;
end $$;
reset role;
select set_config('request.jwt.claim.sub','17500000-0000-0000-0000-000000000001',true),set_config('request.headers','{"x-operator-hotel":"17500000-0000-0000-0000-000000000005"}',true);
set local role authenticated;
do $$ declare q text; begin
 foreach q in array array[
  'select fn_admin_update_staff(''{"staff_id":"17500000-0000-0000-0000-000000000010","role":"manager","reason":"test"}''::jsonb)',
  'select fn_admin_update_staff(''{"staff_id":"17500000-0000-0000-0000-000000000010","email":"takeover@test.local","reason":"test"}''::jsonb)',
  'select fn_admin_staff_invite_target(''17500000-0000-0000-0000-000000000010'')',
  'select fn_admin_invite_staff(''{"email":"new-owner@test.local","full_name":"new owner","role":"owner"}''::jsonb)',
  'select fn_staff_invite(''new-owner2@test.local'',''new owner'',''owner'',array[]::uuid[])',
  'select fn_admin_set_staff_active(''17500000-0000-0000-0000-000000000010'',false,''test'')',
  'select fn_admin_force_logout(''17500000-0000-0000-0000-000000000010'',''test'')',
  'select fn_admin_update_staff(''{"staff_id":"17500000-0000-0000-0000-000000000010","branch_ids":[],"reason":"test"}''::jsonb)',
  'select fn_owner_save_permission_draft(''{"staff_id":"17500000-0000-0000-0000-000000000010","pages":{},"sensitive":[],"reason":"test"}''::jsonb)'
 ] loop
  begin execute q; insert into rf_res values('RF14 operator owner bypass refused: '||q,false);
  exception when insufficient_privilege then insert into rf_res values('RF14 operator owner bypass refused: '||q,true);end;
 end loop;
end $$;
select case when ok then 'PASS' else 'FAIL' end as result,name from rf_res;
do $$ begin if exists(select 1 from rf_res where ok is not true) or (select count(*) from rf_res)<>30 then raise exception 'RT FENCE FAILED';end if;end $$;
rollback;
