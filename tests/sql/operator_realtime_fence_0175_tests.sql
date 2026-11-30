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
insert into auth.users(id,email,email_confirmed_at) values('17500000-0000-0000-0000-000000000001','unlinked-owner@test.local',now()) on conflict (id) do update set email='unlinked-owner@test.local',email_confirmed_at=now();
insert into staff_profiles(id,organization_id,full_name,email,role,is_active,auth_user_id) values('17500000-0000-0000-0000-000000000077','17500000-0000-0000-0000-000000000005','invited owner not signed in','unlinked-owner@test.local','owner',true,null);
create temp table rf_h as select (select md5(string_agg(t::text,'|' order by id)) from staff_profiles t) sp,(select md5(string_agg(t::text,'|' order by staff_id,branch_id)) from branch_memberships t) bm,(select md5(string_agg(t::text,'|' order by staff_id)) from staff_page_access t) pa,(select md5(string_agg(t::text,'|' order by staff_id)) from staff_permission_drafts t) pd;
grant all on rf_h to public;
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

-- RF15 direct table writes by operator context against owner-adjacent rows must change nothing
do $$ declare q text; n bigint; begin
 foreach q in array array[
  'update staff_profiles set role=''manager'' where id=''17500000-0000-0000-0000-000000000010''',
  'update staff_profiles set is_active=false where id=''17500000-0000-0000-0000-000000000010''',
  'update staff_profiles set email=''takeover@test.local'' where id=''17500000-0000-0000-0000-000000000010''',
  'delete from staff_profiles where id=''17500000-0000-0000-0000-000000000010''',
  'delete from branch_memberships where staff_id=''17500000-0000-0000-0000-000000000010''',
  'update branch_memberships set branch_id=branch_id where staff_id=''17500000-0000-0000-0000-000000000010''',
  'delete from staff_page_access where staff_id=''17500000-0000-0000-0000-000000000010''',
  'update staff_page_access set organization_id=organization_id where staff_id=''17500000-0000-0000-0000-000000000010''',
  'delete from staff_permission_drafts where staff_id=''17500000-0000-0000-0000-000000000010''',
  'update staff_permission_drafts set revision=revision+1 where staff_id=''17500000-0000-0000-0000-000000000010'''
 ] loop
  begin execute q; get diagnostics n=row_count;
   insert into rf_res values('RF15 operator direct write affects zero rows: '||q,n=0);
  exception when insufficient_privilege then insert into rf_res values('RF15 operator direct write affects zero rows: '||q,true);end;
 end loop;
end $$;
do $$ begin
 begin insert into staff_profiles(id,organization_id,role) values(gen_random_uuid(),'17500000-0000-0000-0000-000000000005','owner');
  insert into rf_res values('RF15 operator direct insert of owner profile refused',false);
 exception when others then insert into rf_res values('RF15 operator direct insert of owner profile refused',true);end;
end $$;
-- RF16 platform email routes against an owner without the forced audited action
do $$ declare q text; begin
 foreach q in array array[
  'select fn_platform_staff_email_set(''17500000-0000-0000-0000-000000000010'',''takeover@test.local'')',
  'select fn_platform_staff_email_repair_begin(''17500000-0000-0000-0000-000000000010'',false)'
 ] loop
  begin execute q; insert into rf_res values('RF16 email route refused without forced repair: '||q,false);
  exception when others then insert into rf_res values('RF16 email route refused without forced repair: '||q,true);end;
 end loop;
end $$;
-- RF18 self-service routes called in operator context: exact refusal, no claim, no new hotel
do $$ declare j jsonb; st text; msg text; orgs_before bigint; begin
 select count(*) into orgs_before from organizations;
 begin j:=fn_claim_staff_profile('Takeover');
  insert into rf_res values('RF18 operator claim_staff_profile returns exactly PLATFORM_ACCOUNT',coalesce((j->>'ok')::boolean,true)=false and j->>'error'='PLATFORM_ACCOUNT');
 exception when others then insert into rf_res values('RF18 operator claim_staff_profile returns exactly PLATFORM_ACCOUNT',false);end;
 begin perform fn_owner_register_hotel('{"name_ar":"hotel test","branch_name":"main","full_name":"Takeover Owner"}'::jsonb);
  insert into rf_res values('RF18 operator owner_register_hotel refused with 42501 PLATFORM_ACCOUNT',false);
 exception when others then get stacked diagnostics st=returned_sqlstate,msg=message_text;
  insert into rf_res values('RF18 operator owner_register_hotel refused with 42501 PLATFORM_ACCOUNT',st='42501' and msg='PLATFORM_ACCOUNT');end;
 insert into rf_res values('RF18 refused register created no organization',(select count(*) from organizations)=orgs_before);
end $$;
-- RF17 catalog completeness: every authenticated-executable public function that writes owner-adjacent tables is in the reviewed list
insert into rf_res select 'RF17 owner-adjacent writer functions equal the reviewed list: '||coalesce((select string_agg(proname,',' order by proname) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where nspname='public' and prokind='f' and has_function_privilege('authenticated',p.oid,'execute') and proname !~ '^(t_|_)' and pg_get_functiondef(p.oid) ~* '(insert into|update|delete from)\s+(public\.)?(staff_profiles|staff_page_access|branch_memberships|staff_permission_drafts)' and proname not in ('fn_admin_force_logout','fn_admin_invite_staff','fn_admin_set_staff_active','fn_admin_update_staff','fn_claim_staff_profile','fn_owner_register_hotel','fn_owner_save_permission_draft','fn_platform_staff_email_set')),'none'),
 not exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace where nspname='public' and prokind='f' and has_function_privilege('authenticated',p.oid,'execute') and proname !~ '^(t_|_)' and pg_get_functiondef(p.oid) ~* '(insert into|update|delete from)\s+(public\.)?(staff_profiles|staff_page_access|branch_memberships|staff_permission_drafts)' and proname not in ('fn_admin_force_logout','fn_admin_invite_staff','fn_admin_set_staff_active','fn_admin_update_staff','fn_claim_staff_profile','fn_owner_register_hotel','fn_owner_save_permission_draft','fn_platform_staff_email_set'));
-- RF20 fixtures are inserted by the RF19 block below
-- RF19 exact case: an unlinked invited owner row whose email matches the caller, operator header naming that hotel
do $$ declare j jsonb; begin
 begin j:=fn_claim_staff_profile('Takeover');
  insert into rf_res values('RF19a operator account cannot claim the unlinked owner row (PLATFORM_ACCOUNT)',coalesce((j->>'ok')::boolean,false)=false and j->>'error'='PLATFORM_ACCOUNT');
 exception when others then insert into rf_res values('RF19a operator account cannot claim the unlinked owner row (PLATFORM_ACCOUNT)',false);end;
end $$;
reset role;
insert into rf_res select 'RF19a unlinked owner row still unlinked',(select auth_user_id is null from staff_profiles where id='17500000-0000-0000-0000-000000000077');
delete from platform_operators where auth_user_id='17500000-0000-0000-0000-000000000001';
select set_config('request.jwt.claim.sub','17500000-0000-0000-0000-000000000001',true),set_config('request.headers','{"x-operator-hotel":"17500000-0000-0000-0000-000000000005"}',true);
set local role authenticated;
do $$ declare j jsonb; begin
 begin j:=fn_claim_staff_profile('Takeover');
  insert into rf_res values('RF19b even with operator status removed, the owner role is never claimable (NO_INVITATION)',coalesce((j->>'ok')::boolean,false)=false and j->>'error'='NO_INVITATION');
 exception when others then insert into rf_res values('RF19b even with operator status removed, the owner role is never claimable (NO_INVITATION)',false);end;
end $$;
reset role;
insert into rf_res select 'RF19b unlinked owner row still unlinked',(select auth_user_id is null from staff_profiles where id='17500000-0000-0000-0000-000000000077');
reset role;
insert into rf_res select 'RF15 staff_profiles, memberships, page access and drafts unchanged after all operator direct writes', (select sp from rf_h) is not distinct from (select md5(string_agg(t::text,'|' order by id)) from staff_profiles t) and (select bm from rf_h) is not distinct from (select md5(string_agg(t::text,'|' order by staff_id,branch_id)) from branch_memberships t) and (select pa from rf_h) is not distinct from (select md5(string_agg(t::text,'|' order by staff_id)) from staff_page_access t) and (select pd from rf_h) is not distinct from (select md5(string_agg(t::text,'|' order by staff_id)) from staff_permission_drafts t);
reset role;
insert into auth.users(id,email,email_confirmed_at) values('17500000-0000-0000-0000-000000000078','pending-owner@test.local',now()) on conflict (id) do update set email='pending-owner@test.local',email_confirmed_at=now();
insert into staff_profiles(id,organization_id,full_name,email,role,is_active,auth_user_id) values('17500000-0000-0000-0000-000000000079','17500000-0000-0000-0000-000000000005','invited owner two','pending-owner@test.local','owner',true,null);
create temp table rf_o as select count(*) n from organizations;
grant all on rf_o to public;
select set_config('request.jwt.claim.sub','17500000-0000-0000-0000-000000000078',true),set_config('request.headers','{"x-operator-hotel":"17500000-0000-0000-0000-000000000005"}',true);
set local role authenticated;
do $$ declare st text; msg text; begin
 begin perform fn_owner_register_hotel('{"name_ar":"hotel test","branch_name":"main","full_name":"Pending Owner"}'::jsonb);
  insert into rf_res values('RF20 non-operator with email of an unlinked owner row: register refused with 42501 ACCOUNT_PENDING_LINK',false);
 exception when others then get stacked diagnostics st=returned_sqlstate,msg=message_text;
  insert into rf_res values('RF20 non-operator with email of an unlinked owner row: register refused with 42501 ACCOUNT_PENDING_LINK',st='42501' and msg='ACCOUNT_PENDING_LINK');end;
end $$;
reset role;
insert into rf_res select 'RF20 no organization created and the owner row is still unlinked',(select n from rf_o)=(select count(*) from organizations) and (select auth_user_id is null from staff_profiles where id='17500000-0000-0000-0000-000000000079');
select case when ok then 'PASS' else 'FAIL' end as result,name from rf_res;
do $$ begin if exists(select 1 from rf_res where ok is not true) or (select count(*) from rf_res)<>54 then raise exception 'RT FENCE FAILED';end if;end $$;
rollback;
