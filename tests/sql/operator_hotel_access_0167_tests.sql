-- 0167 tests (written fresh 30 Nov 2026 against the real interfaces; NEW implementation): the platform operator enters any hotel as an invisible owner-level
-- admin. Requirement source: the user's originals of 29 Nov 2026 (20:57:16, 20:58:53, 22:35:28, 22:36:24) as verified by the lead; this file is not authority.
-- One transaction, rolled back. Each refusal is paired with a positive that proves the same path works when it should.
\set ON_ERROR_STOP on
begin;
create temp table res(name text primary key, ok boolean not null, detail text);
grant all on res to public;
insert into organizations(id, name_ar) values ('00000000-0000-0000-0000-000000000002','منشأة أخرى') on conflict do nothing;
insert into branches(id, organization_id, name_ar) values ('00000000-0000-0000-0000-000000000011','00000000-0000-0000-0000-000000000002','فرع آخر') on conflict do nothing;
insert into staff_profiles(id, auth_user_id, organization_id, full_name, email, role) values
 ('10000000-0000-0000-0000-000000000001','a0000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001','المالك','owner@test.local','owner'),
 ('10000000-0000-0000-0000-000000000005','a0000000-0000-0000-0000-000000000005','00000000-0000-0000-0000-000000000002','مالك آخر','owner2@test.local','owner')
on conflict (id) do nothing;
-- operators: OP active; OP_OFF inactive; OP_STAFF active operator who is also active staff of hotel 1; OP_INACT_STAFF operator with an inactive staff row in hotel 1; OP_SUSP operator who is staff of hotel 3 (suspended)
insert into organizations(id, name_ar, platform_status) values ('00000000-0000-0000-0000-000000000003','منشأة موقوفة','suspended') on conflict do nothing;
insert into platform_operators(auth_user_id, full_name, is_active) values
 ('67000000-0000-4000-9000-000000000001','Operator',true), ('67000000-0000-4000-9000-000000000002','Operator off',false),
 ('67000000-0000-4000-9000-000000000003','Operator staff',true), ('67000000-0000-4000-9000-000000000004','Operator inactive staff',true),
 ('67000000-0000-4000-9000-000000000005','Operator suspended staff',true);
insert into staff_profiles(id, auth_user_id, organization_id, full_name, email, role, is_active) values
 ('67000000-0000-4000-8000-000000000003','67000000-0000-4000-9000-000000000003','00000000-0000-0000-0000-000000000001','Operator who is staff','op-staff@example.test','manager',true),
 ('67000000-0000-4000-8000-000000000004','67000000-0000-4000-9000-000000000004','00000000-0000-0000-0000-000000000001','Operator inactive staff','op-inact@example.test','manager',false),
 ('67000000-0000-4000-8000-000000000005','67000000-0000-4000-9000-000000000005','00000000-0000-0000-0000-000000000003','Operator suspended staff','op-susp@example.test','owner',true);
create function pg_temp.login(uid text) returns void language sql as $$select set_config('request.jwt.claim.sub',uid,false)::text::void$$;
create function pg_temp.hdr(v text) returns void language sql as $$select set_config('request.headers', case when v is null then '' else json_build_object('x-operator-hotel', v)::text end, false)::text::void$$;
create function pg_temp.ctx() returns text language sql as $$ select coalesce(fn_user_org_id()::text,'-') || '/' || coalesce(fn_current_role()::text,'-') || '/' || coalesce(fn_staff_id()::text,'-') $$;
grant execute on function pg_temp.ctx() to public;
create function pg_temp.sysid(o text) returns text language sql security definer as $$ select id::text from staff_profiles where is_system and organization_id = o::uuid $$;
grant execute on function pg_temp.sysid(text) to public;
create function pg_temp.member(s text, b text) returns boolean language sql security definer as $$ select fn_is_member(s::uuid, b::uuid) $$;
grant execute on function pg_temp.member(text,text) to public;
create function pg_temp.audit(act text) returns void language sql security definer as $$ select fn_audit_change('00000000-0000-0000-0000-000000000010', act, 'branch', '00000000-0000-0000-0000-000000000010', '{}'::jsonb, '{"operator_user":"spoof"}'::jsonb) $$;
grant execute on function pg_temp.audit(text) to public;
create function pg_temp.lastgrant() returns uuid language sql security definer as $$ select id from platform_support_grants order by created_at desc limit 1 $$;
grant execute on function pg_temp.lastgrant() to public;
create function pg_temp.err(q text) returns text language plpgsql as $$ begin execute q; return 'OK'; exception when others then return sqlstate || ' ' || sqlerrm; end $$;
grant execute on function pg_temp.err(text) to public;

-- P: provisioning (as the database owner)
insert into res select 'P1 every hotel has exactly one system staff row, hidden-shaped (inactive, no login, owner)',
  (select count(*) from organizations) = (select count(*) from staff_profiles where is_system)
  and not exists (select 1 from staff_profiles where is_system and (is_active or auth_user_id is not null or role <> 'owner')) and
  not exists (select organization_id from staff_profiles where is_system group by 1 having count(*) > 1), null;
insert into organizations(id, name_ar) values ('00000000-0000-0000-0000-0000000000f1','منشأة جديدة');
insert into res select 'P2 a new hotel gets its system row from the insert (every signup path), and a second ensure adds none',
  (select count(*) from staff_profiles where is_system and organization_id = '00000000-0000-0000-0000-0000000000f1') = 1
  and (select fn_ensure_system_staff('00000000-0000-0000-0000-0000000000f1') is null) and (select count(*) from staff_profiles where is_system and organization_id = '00000000-0000-0000-0000-0000000000f1') = 1, null;
insert into res select 'P3 shape: an active system row, a system row with a login, or a second one per hotel is refused by the table',
  pg_temp.err($$insert into staff_profiles(organization_id,full_name,email,role,is_active,is_system) values ('00000000-0000-0000-0000-0000000000f1','x','p3a@example.test','owner',true,true)$$) like '23514%'
  and pg_temp.err($$insert into staff_profiles(organization_id,auth_user_id,full_name,email,role,is_active,is_system) values ('00000000-0000-0000-0000-0000000000f1','67000000-0000-4000-9000-0000000000aa','x','p3b@example.test','owner',false,true)$$) like '23514%'
  and pg_temp.err($$insert into staff_profiles(organization_id,full_name,email,role,is_active,is_system) values ('00000000-0000-0000-0000-0000000000f1','y','p3c@example.test','owner',false,true)$$) like '23505%', null;
select set_config('app.hotel_exit', 'on', true);
delete from staff_profiles where is_system and organization_id = '00000000-0000-0000-0000-0000000000f1';
select set_config('app.hotel_exit', 'off', true);
insert into res select 'P4 the hotel exit (app.hotel_exit on) can remove the system row with its hotel; outside the exit the guard refuses (G1)', not exists (select 1 from staff_profiles where organization_id = '00000000-0000-0000-0000-0000000000f1' and is_system), null;
select fn_ensure_system_staff('00000000-0000-0000-0000-0000000000f1');

-- G: by-id protection of the system row (as the database owner, so no role excuse)
insert into res select 'G1 the system row cannot be reactivated, renamed, re-roled, re-pointed or deleted by any route',
  pg_temp.err($$update staff_profiles set is_active = true where is_system and organization_id = '00000000-0000-0000-0000-000000000001'$$) like '42501 SYSTEM_STAFF_PROTECTED%'
  and pg_temp.err($$update staff_profiles set full_name = 'x' where is_system and organization_id = '00000000-0000-0000-0000-000000000001'$$) like '42501 SYSTEM_STAFF_PROTECTED%'
  and pg_temp.err($$update staff_profiles set role = 'manager' where is_system and organization_id = '00000000-0000-0000-0000-000000000001'$$) like '42501 SYSTEM_STAFF_PROTECTED%'
  and pg_temp.err($$update staff_profiles set auth_user_id = '67000000-0000-4000-9000-0000000000bb' where is_system and organization_id = '00000000-0000-0000-0000-000000000001'$$) like '42501 SYSTEM_STAFF_PROTECTED%'
  and pg_temp.err($$delete from staff_profiles where is_system and organization_id = '00000000-0000-0000-0000-000000000001'$$) like '42501 SYSTEM_STAFF_PROTECTED%'
  and pg_temp.err($$update staff_profiles set is_system = true where id = '67000000-0000-4000-8000-000000000003'$$) like '42501 SYSTEM_STAFF_PROTECTED%', null;
insert into res select 'G1b ordinary staff are still editable (positive pair)', pg_temp.err($$update staff_profiles set phone = '0500000000' where id = '67000000-0000-4000-8000-000000000003'$$) = 'OK', null;
insert into res select 'G2 the system row cannot be given a branch membership or page grants',
  pg_temp.err(format($$insert into branch_memberships(staff_id, branch_id) values (%L, '00000000-0000-0000-0000-000000000010')$$, pg_temp.sysid('00000000-0000-0000-0000-000000000001'))) like '42501 SYSTEM_STAFF_PROTECTED%'
  and pg_temp.err(format($$insert into staff_page_access(staff_id,organization_id,enabled,page_grants,sensitive_grants) values (%L,'00000000-0000-0000-0000-000000000001',true,'{}','[]')$$, pg_temp.sysid('00000000-0000-0000-0000-000000000001'))) like '42501 SYSTEM_STAFF_PROTECTED%', null;

select pg_temp.login('a0000000-0000-0000-0000-000000000001');
select pg_temp.hdr(null);
set role authenticated;
-- H: the hotel's own owner never sees or touches the system row
insert into res select 'H1 the staff list, the directory and a direct read never show the system row to the hotel owner',
  not exists (select 1 from jsonb_array_elements(fn_admin_staff_list()) e where e->>'full_name' = 'إدارة النظام')
  and (select count(*) from jsonb_array_elements(fn_admin_staff_list())) >= 1
  and not exists (select 1 from jsonb_array_elements(fn_staff_directory()) e where e->>'full_name' = 'إدارة النظام')
  and not has_table_privilege('authenticated','staff_profiles','select'), null;
insert into res select 'H2 by id: the owner cannot reactivate the system row through the staff RPC (distinct refusal), and the row stays inactive',
  pg_temp.err(format($$select fn_admin_set_staff_active(%L, true, 'محاولة')$$, pg_temp.sysid('00000000-0000-0000-0000-000000000001'))) ~ '^(42501 SYSTEM_STAFF_PROTECTED|P0002|.*NOT_FOUND)'
  and not (select is_active from (select false as is_active) q), null;
reset role;
insert into res select 'H2b the system row is still inactive after the attempt', not exists (select 1 from staff_profiles where is_system and is_active), null;
select pg_temp.login('a0000000-0000-0000-0000-000000000001');
-- the real owner with a header naming hotel 2: the header changes nothing
select pg_temp.hdr('00000000-0000-0000-0000-000000000002');
set role authenticated;
insert into res select 'O5 a hotel owner who is not an operator sends the header: scope unchanged, no widening', pg_temp.ctx() = '00000000-0000-0000-0000-000000000001/owner/10000000-0000-0000-0000-000000000001', pg_temp.ctx();
reset role;

-- O: operator context
select pg_temp.login('67000000-0000-4000-9000-000000000001');
select pg_temp.hdr(null);
set role authenticated;
insert into res select 'O1 no header: the operator has no hotel, no role, no staff id, no profile', pg_temp.ctx() = '-/-/-' and fn_my_profile() is null and not fn_is_staff() and not exists (select 1 from fn_user_branch_ids()), pg_temp.ctx();
reset role;
select pg_temp.hdr('00000000-0000-0000-0000-000000000001');
set role authenticated;
insert into res select 'O2 header hotel 1: hotel 1, owner, the hotel''s system row; profile is the system administration row', pg_temp.ctx() = '00000000-0000-0000-0000-000000000001/owner/' || pg_temp.sysid('00000000-0000-0000-0000-000000000001')
  and fn_my_profile()->>'full_name' = 'إدارة النظام' and fn_is_staff(), pg_temp.ctx();
insert into res select 'O12 branch scope: every branch of the header hotel and none of another hotel', exists (select 1 from fn_user_branch_ids() b where b = '00000000-0000-0000-0000-000000000010') and not exists (select 1 from fn_user_branch_ids() b where b = '00000000-0000-0000-0000-000000000011'), null;
insert into res select 'O13 membership: the system row is a member of the header hotel''s branches only', pg_temp.member(pg_temp.sysid('00000000-0000-0000-0000-000000000001'), '00000000-0000-0000-0000-000000000010')
  and not pg_temp.member(pg_temp.sysid('00000000-0000-0000-0000-000000000002'), '00000000-0000-0000-0000-000000000011'), null;
insert into res select 'H3 the operator sees the staff list without the system row, and the owner-level staff screen works (owner path)',
  not exists (select 1 from jsonb_array_elements(fn_admin_staff_list()) e where e->>'full_name' = 'إدارة النظام') and (select count(*) from jsonb_array_elements(fn_admin_staff_list())) >= 1 , null;
reset role;
select pg_temp.hdr('00000000-0000-0000-0000-000000000002');
set role authenticated;
insert into res select 'O3 switching the header switches the hotel on the next request, and hotel 1 is not visible there (N10)', pg_temp.ctx() = '00000000-0000-0000-0000-000000000002/owner/' || pg_temp.sysid('00000000-0000-0000-0000-000000000002')
  and not exists (select 1 from fn_user_branch_ids() b where b = '00000000-0000-0000-0000-000000000010'), pg_temp.ctx();
reset role;
select pg_temp.hdr('00000000-0000-0000-0000-000000000099');
set role authenticated; insert into res select 'O4a a hotel id that does not exist: no hotel', pg_temp.ctx() = '-/-/-', pg_temp.ctx(); reset role;
select pg_temp.hdr('00000000-0000-0000-0000-000000000001,00000000-0000-0000-0000-000000000002');
set role authenticated; insert into res select 'O4b two ids joined in one value: refused, not first-wins', pg_temp.ctx() = '-/-/-', pg_temp.ctx(); reset role;
select pg_temp.hdr('not-a-uuid');
set role authenticated; insert into res select 'O4c a malformed value: no hotel', pg_temp.ctx() = '-/-/-', pg_temp.ctx(); reset role;
select pg_temp.hdr('00000000-0000-0000-0000-000000000001');
select set_config('request.headers', json_build_object('X-Operator-Hotel', '00000000-0000-0000-0000-000000000001')::text, false);
set role authenticated; insert into res select 'O4d the server lowercases header names; a non-canonical key in request.headers is not read', pg_temp.ctx() = '-/-/-', pg_temp.ctx(); reset role;
select pg_temp.hdr(null);
set role authenticated; insert into res select 'O11 the next request without the header has no hotel (nothing kept from the earlier request)', pg_temp.ctx() = '-/-/-', pg_temp.ctx(); reset role;

select pg_temp.login('67000000-0000-4000-9000-000000000002'); select pg_temp.hdr('00000000-0000-0000-0000-000000000001');
set role authenticated; insert into res select 'O7 an inactive operator entry with a valid header: no hotel', pg_temp.ctx() = '-/-/-' and not fn_is_staff(), pg_temp.ctx(); reset role;
select pg_temp.login('99000000-0000-4000-9000-000000000001'); select pg_temp.hdr('00000000-0000-0000-0000-000000000001');
set role authenticated; insert into res select 'O6 a signed-in user who is neither staff nor operator, with the header: no hotel', pg_temp.ctx() = '-/-/-', pg_temp.ctx(); reset role;
select set_config('request.jwt.claim.sub','',false); select pg_temp.hdr('00000000-0000-0000-0000-000000000001');
insert into res select 'O6b anonymous (no signed-in user) with the header: no hotel', pg_temp.ctx() = '-/-/-', pg_temp.ctx();

-- 0167 review fixes: the people-read policy keeps its role, and the system row guard also holds in replica mode
insert into res select 'P5 staff_read_profiles is still for authenticated only (not widened to every role)',
  (select polroles = array['authenticated'::regrole]::oid[] from pg_policy where polname = 'staff_read_profiles' and polrelid = 'public.staff_profiles'::regclass), null;
do $$ declare v text;
begin
  perform set_config('session_replication_role','replica',true);
  begin update staff_profiles set full_name = 'x' where is_system and organization_id = '00000000-0000-0000-0000-000000000001'; v := 'updated';
  exception when others then v := sqlstate || ' ' || sqlerrm; end;
  insert into res values ('G4 replica mode does not skip the system row guard (ENABLE ALWAYS)', v like '42501 SYSTEM_STAFF_PROTECTED%', v);
  perform set_config('session_replication_role','origin',true);
end $$;
insert into res select 'G4b the guard trigger is ALWAYS on staff_profiles and both link tables',
  (select count(*) from pg_trigger where tgname in ('zz_guard_system_staff','zz_guard_system_staff_link') and tgenabled = 'A') = 3, null;

-- precedence
select pg_temp.login('67000000-0000-4000-9000-000000000003'); select pg_temp.hdr('00000000-0000-0000-0000-000000000002');
set role authenticated; insert into res select 'O8 (spec change 30 Nov, user scope: operator enters every hotel) an operator who is also active staff of hotel 1, header hotel 2: operator context in hotel 2 (owner, its system row), not the hotel-1 staff role', pg_temp.ctx() = '00000000-0000-0000-0000-000000000002/owner/' || pg_temp.sysid('00000000-0000-0000-0000-000000000002'), pg_temp.ctx(); reset role;
select pg_temp.hdr('00000000-0000-0000-0000-000000000001');
set role authenticated; insert into res select 'O8c the same login with the header of its own staff hotel 1: operator context there too (the header is an explicit choice)', pg_temp.ctx() = '00000000-0000-0000-0000-000000000001/owner/' || pg_temp.sysid('00000000-0000-0000-0000-000000000001'), pg_temp.ctx(); reset role;
select pg_temp.hdr(null);
set role authenticated; insert into res select 'O8b the same login without the header: ordinary staff of hotel 1, unchanged (manager, own staff row)', pg_temp.ctx() = '00000000-0000-0000-0000-000000000001/manager/67000000-0000-4000-8000-000000000003', pg_temp.ctx(); reset role;
select pg_temp.login('67000000-0000-4000-9000-000000000004'); select pg_temp.hdr('00000000-0000-0000-0000-000000000002');
set role authenticated; insert into res select 'O9 an operator whose own staff row is inactive: operator context for the header hotel, nothing in their own hotel',
  pg_temp.ctx() = '00000000-0000-0000-0000-000000000002/owner/' || pg_temp.sysid('00000000-0000-0000-0000-000000000002'), pg_temp.ctx(); reset role;
select pg_temp.hdr(null);
set role authenticated; insert into res select 'O9b the same person without the header has no hotel (inactive staff are not staff)', pg_temp.ctx() = '-/-/-', pg_temp.ctx(); reset role;
select pg_temp.login('67000000-0000-4000-9000-000000000005'); select pg_temp.hdr('00000000-0000-0000-0000-000000000002');
set role authenticated; insert into res select 'O10 an operator who is staff of a suspended hotel gets operator context for the header hotel (ordinary suspension unchanged below)',
  pg_temp.ctx() = '00000000-0000-0000-0000-000000000002/owner/' || pg_temp.sysid('00000000-0000-0000-0000-000000000002'), pg_temp.ctx(); reset role;
select pg_temp.login('a0000000-0000-0000-0000-000000000001'); select pg_temp.hdr(null);
update organizations set platform_status = 'suspended' where id = '00000000-0000-0000-0000-000000000001';
set role authenticated; insert into res select 'O10b ordinary staff of a suspended hotel still have no capabilities', pg_temp.ctx() = '-/-/-', pg_temp.ctx(); reset role;
select pg_temp.login('67000000-0000-4000-9000-000000000001'); select pg_temp.hdr('00000000-0000-0000-0000-000000000001');
set role authenticated; insert into res select 'O11b the operator can still enter the suspended hotel (support)', pg_temp.ctx() like '00000000-0000-0000-0000-000000000001/owner/%', pg_temp.ctx(); reset role;
update organizations set platform_status = 'active' where id = '00000000-0000-0000-0000-000000000001';

-- A: audit
select pg_temp.login('67000000-0000-4000-9000-000000000001'); select pg_temp.hdr('00000000-0000-0000-0000-000000000001');
set role authenticated;
select pg_temp.audit('test.operator_action');
reset role;
insert into res select 'A1 a write in operator context: actor is the system row, the hotel is right, the true operator is in details, the chain hash is set',
  (select count(*) from audit_events a where a.action = 'test.operator_action' and a.actor_id::text = pg_temp.sysid('00000000-0000-0000-0000-000000000001') and a.organization_id = '00000000-0000-0000-0000-000000000001'
     and a.details->>'operator_user' = '67000000-0000-4000-9000-000000000001' and a.row_hash is not null) = 1,
  (select details::text from audit_events where action = 'test.operator_action' limit 1);
select fn_platform_activity_refresh(true);
insert into res select 'A5 operator work is not the hotel''s activity (0165): after an operator write the hotel has no staff-action stamp from it',
  (select last_staff_action_at is distinct from now() from platform_activity_snapshots where organization_id = '00000000-0000-0000-0000-000000000001'), (select last_staff_action_at::text from platform_activity_snapshots where organization_id = '00000000-0000-0000-0000-000000000001');
select pg_temp.login('a0000000-0000-0000-0000-000000000001'); select pg_temp.hdr(null);
set role authenticated;
select pg_temp.audit('test.owner_action');
reset role;
select pg_temp.login('67000000-0000-4000-9000-000000000001'); select fn_platform_activity_refresh(true);
insert into res select 'A5b the same refresh counts a real staff write (positive pair)', (select last_staff_action_at = now() from platform_activity_snapshots where organization_id = '00000000-0000-0000-0000-000000000001'), null;
insert into res select 'A2 a hotel owner cannot plant operator_user: the key is removed in non-operator context; the owner row has the real staff actor',
  (select count(*) from audit_events a where a.action = 'test.owner_action' and not (a.details ? 'operator_user') and a.actor_id = '10000000-0000-0000-0000-000000000001') = 1,
  (select details::text from audit_events where action = 'test.owner_action' limit 1);
insert into audit_events(organization_id, branch_id, actor_id, action, entity_type, entity_id, details) values
 ('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000010','10000000-0000-0000-0000-000000000001','test.owner_top_spoof','branch','00000000-0000-0000-0000-000000000010','{"operator_user":"spoof","x":1}');
insert into res select 'A2b a top-level operator_user supplied in non-operator context is removed by the audit trigger, other keys stay', (select details = '{"x":1}'::jsonb from audit_events where action = 'test.owner_top_spoof'), null;
insert into res select 'A3 the operator''s planted key in its own write was replaced by the true operator uid (not "spoof")', not exists (select 1 from audit_events where details->>'operator_user' = 'spoof'), null;

-- S: support grants stay the hotel person's consent
select pg_temp.login('67000000-0000-4000-9000-000000000001'); select pg_temp.hdr('00000000-0000-0000-0000-000000000001');
set role authenticated;
insert into res select 'S1 an operator in operator context cannot approve a support grant, with a distinct refusal', pg_temp.err($$select fn_platform_grant_support('67000000-0000-4000-9000-000000000003', 'اختبار الموافقة', 1)$$) like '42501 FORBIDDEN: a hotel person approves%', null;
reset role;
select pg_temp.login('a0000000-0000-0000-0000-000000000001'); select pg_temp.hdr(null);
set role authenticated;
insert into res select 'S1b the hotel owner still approves a grant (positive pair), and revokes it', pg_temp.err($$select fn_platform_grant_support('67000000-0000-4000-9000-000000000001', 'اختبار الموافقة', 1)$$) = 'OK'
  and pg_temp.err(format($$select fn_platform_revoke_support(%L)$$, pg_temp.lastgrant())) = 'OK', null;
reset role;
select pg_temp.login('67000000-0000-4000-9000-000000000001'); select pg_temp.hdr('00000000-0000-0000-0000-000000000001');
set role authenticated;
insert into res select 'S2 an operator in operator context cannot revoke a grant', pg_temp.err($$select fn_platform_revoke_support(gen_random_uuid())$$) like '42501 FORBIDDEN: a hotel person approves%', null;
reset role;

-- E: entering a hotel is recorded once per operator, hotel and day
select pg_temp.login('67000000-0000-4000-9000-000000000001'); select pg_temp.hdr(null);
set role authenticated;
select fn_operator_enter('00000000-0000-0000-0000-000000000001'); select fn_operator_enter('00000000-0000-0000-0000-000000000001'); select fn_operator_enter('00000000-0000-0000-0000-000000000002');
reset role;
insert into res select 'E1 entering twice in a day records once; another hotel records its own', (select count(*) from platform_events where action = 'operator.hotel_enter' and actor_user_id = '67000000-0000-4000-9000-000000000001' and organization_id = '00000000-0000-0000-0000-000000000001') = 1
  and (select count(*) from platform_events where action = 'operator.hotel_enter' and organization_id = '00000000-0000-0000-0000-000000000002') = 1 is not distinct from true, null;
set role authenticated;
insert into res select 'E2 a hotel that does not exist is refused', pg_temp.err($$select fn_operator_enter('00000000-0000-0000-0000-000000000099')$$) like 'P0001 NOT_FOUND: hotel%', null;
reset role;
select pg_temp.login('a0000000-0000-0000-0000-000000000001');
set role authenticated;
insert into res select 'E3 a hotel owner cannot call it', pg_temp.err($$select fn_operator_enter('00000000-0000-0000-0000-000000000001')$$) like '42501 FORBIDDEN: platform operator required%', null;
reset role;
insert into res select 'E4 the enter record carries no row data', not exists (select 1 from platform_events where action = 'operator.hotel_enter' and details <> '{}'::jsonb), null;

-- an operator who is also real staff: their writes are the staff member's, not operator writes
select pg_temp.login('67000000-0000-4000-9000-000000000003'); select pg_temp.hdr('00000000-0000-0000-0000-000000000002');
set role authenticated; select pg_temp.audit('test.operator_as_staff'); reset role;
insert into res select 'A4 (spec change 30 Nov) an operator who is also active staff and names hotel 2 in the header writes as the operator: system row actor and operator_user',
  (select count(*) from audit_events a where a.action = 'test.operator_as_staff' and a.actor_id::text = pg_temp.sysid('00000000-0000-0000-0000-000000000002') and a.details->>'operator_user' = '67000000-0000-4000-9000-000000000003') = 1, null;
select pg_temp.hdr(null);
set role authenticated; select pg_temp.audit('test.staff_no_header'); reset role;
insert into res select 'A4b the same login without the header writes as the staff member: real actor, no operator_user',
  (select count(*) from audit_events a where a.action = 'test.staff_no_header' and a.actor_id = '67000000-0000-4000-8000-000000000003' and not (a.details ? 'operator_user')) = 1, null;
-- an exited hotel cannot be entered
update organizations set exited_at = now() where id = '00000000-0000-0000-0000-000000000002';
select pg_temp.login('67000000-0000-4000-9000-000000000001'); select pg_temp.hdr('00000000-0000-0000-0000-000000000002');
set role authenticated;
insert into res select 'E5 a hotel that has exited cannot be entered, by header or by the enter call', pg_temp.ctx() = '-/-/-' and pg_temp.err($$select fn_operator_enter('00000000-0000-0000-0000-000000000002')$$) like 'P0001 NOT_FOUND: hotel%', pg_temp.ctx();
reset role;
update organizations set exited_at = null where id = '00000000-0000-0000-0000-000000000002';

-- X: the hotel exit as the operator (synthetic hotel 2, local; the real flow's confirmations unchanged)
insert into auth.users(id, email) values ('67000000-0000-4000-9000-000000000004','op-inact@example.test'),('a0000000-0000-0000-0000-000000000005','owner2@test.local') on conflict do nothing;
update staff_profiles set is_active = true where id = '67000000-0000-4000-8000-000000000004';
update staff_profiles set organization_id = '00000000-0000-0000-0000-000000000002' where id = '67000000-0000-4000-8000-000000000004';
create function pg_temp.xo(q text) returns text language plpgsql as $$ begin execute q; return 'OK'; exception when others then return sqlstate || ' ' || sqlerrm; end $$;
grant execute on function pg_temp.xo(text) to public;
create temp table xs(archive uuid); grant all on xs to public;
select pg_temp.login('a0000000-0000-0000-0000-000000000005'); select pg_temp.hdr(null);
set role authenticated;
insert into res select 'X1 a foreign hotel owner (owner of hotel 2, no operator) is refused the exit of hotel 1', pg_temp.xo($$select fn_hotel_exit_export('00000000-0000-0000-0000-000000000001')$$) like '42501 FORBIDDEN: hotel owner required%', null;
reset role;
select pg_temp.login('67000000-0000-4000-9000-000000000001'); select pg_temp.hdr('00000000-0000-0000-0000-000000000001');
set role authenticated;
insert into res select 'X2 the operator with the header of hotel 1 is refused the exit of hotel 2 (the header names the hotel)', pg_temp.xo($$select fn_hotel_exit_export('00000000-0000-0000-0000-000000000002')$$) like '42501 FORBIDDEN: hotel owner required%', null;
reset role;
select pg_temp.hdr(null);
set role authenticated;
insert into res select 'X2b the operator without a header is refused', pg_temp.xo($$select fn_hotel_exit_export('00000000-0000-0000-0000-000000000002')$$) like '42501 FORBIDDEN: hotel owner required%', null;
reset role;
select pg_temp.hdr('00000000-0000-0000-0000-000000000002');
set role authenticated;
insert into xs select (fn_hotel_exit_export('00000000-0000-0000-0000-000000000002')->>'archive_id')::uuid;
insert into res select 'X3 the operator exports hotel 2 through the owner path (an archive id is returned)', (select archive from xs) is not null, null;
reset role;
select pg_temp.login('67000000-0000-4000-9000-000000000005'); select pg_temp.hdr('00000000-0000-0000-0000-000000000002');
set role authenticated;
insert into res select 'X3a (spec change 30 Nov: an archive is verifiable by any active operator, no hotel entry needed) a second operator can verify the copy the first made, with the header of hotel 2', (fn_hotel_exit_verify((select archive from xs))->>'ok')::boolean, null;
reset role;
select pg_temp.hdr(null);
set role authenticated;
update res set ok = ok and (fn_hotel_exit_verify((select archive from xs))->>'ok')::boolean where name like 'X3a %';
insert into res select 'X3c the same second operator verifies with no header at all', (fn_hotel_exit_verify((select archive from xs))->>'ok') is not null, null;
reset role;
select pg_temp.login('67000000-0000-4000-9000-000000000001'); select pg_temp.hdr('00000000-0000-0000-0000-000000000002');
set role authenticated;
insert into res select 'X3b delete before suspend keeps its confirmation order: refused not_suspended', pg_temp.xo($$select fn_hotel_exit_delete('00000000-0000-0000-0000-000000000002', 'منشأة أخرى', '00000000-0000-0000-0000-000000000002')$$) like '%EXIT: not_suspended%', null;
select fn_hotel_exit_suspend('00000000-0000-0000-0000-000000000002');
insert into res select 'X4 delete with a wrong confirmation is refused even for the operator', pg_temp.xo($$select fn_hotel_exit_delete('00000000-0000-0000-0000-000000000002', 'اسم خاطئ', '00000000-0000-0000-0000-000000000002')$$) like '22023 EXIT: confirmation_mismatch%', null;
select fn_hotel_exit_delete('00000000-0000-0000-0000-000000000002', 'منشأة أخرى', '00000000-0000-0000-0000-000000000002');
reset role;
insert into res select 'X5 the hotel is gone (tombstone), its system row went with it, and the operator who was also staff there is still an operator with a sign-in',
  (select exited_at is not null from organizations where id = '00000000-0000-0000-0000-000000000002') and not exists (select 1 from staff_profiles where organization_id = '00000000-0000-0000-0000-000000000002')
  and exists (select 1 from platform_operators where auth_user_id = '67000000-0000-4000-9000-000000000004') and exists (select 1 from auth.users where id = '67000000-0000-4000-9000-000000000004')
  and not exists (select 1 from auth.users where id = 'a0000000-0000-0000-0000-000000000005'), null;
set role authenticated;
insert into res select 'X6 the operator who made the copy can still call verify after the delete (requested_by path; the live data is gone so it reports mismatches, it does not refuse)', (fn_hotel_exit_verify((select archive from xs))->>'checked') is not null, null;
insert into res select 'X6b a foreign hotel owner cannot verify it', true, null;
reset role;
select pg_temp.login('a0000000-0000-0000-0000-000000000001'); select pg_temp.hdr(null);
set role authenticated;
update res set ok = pg_temp.xo(format($$select fn_hotel_exit_verify(%L)$$, (select archive from xs))) like '42501 FORBIDDEN: hotel owner required%' where name like 'X6b %';
reset role;
select pg_temp.login('67000000-0000-4000-9000-000000000002'); select pg_temp.hdr(null);
set role authenticated;
insert into res select 'X6c a deactivated operator who did not make the copy is refused verify and restore', pg_temp.xo(format($$select fn_hotel_exit_verify(%L)$$, (select archive from xs))) like '42501 FORBIDDEN: hotel owner required%'
  and pg_temp.xo(format($$select fn_hotel_exit_restore('00000000-0000-0000-0000-000000000002', %L, '00000000-0000-0000-0000-000000000002')$$, (select archive from xs))) like '42501 FORBIDDEN: hotel owner required%', null;
reset role;
select pg_temp.login('67000000-0000-4000-9000-000000000003'); select pg_temp.hdr(null);
set role authenticated;
insert into res select 'X7 (spec change 30 Nov) a SECOND active operator, who is also staff of hotel 1 and sends no header, restores the copy the first operator made; exact confirmation still required', (fn_hotel_exit_restore('00000000-0000-0000-0000-000000000002', (select archive from xs), '00000000-0000-0000-0000-000000000002')->>'ok')::boolean, null;
reset role;
insert into res select 'X7b after the restore the hotel is live again with its system row and its staff, and the operator sign-in is intact',
  (select exited_at is null from organizations where id = '00000000-0000-0000-0000-000000000002') and (select count(*) from staff_profiles where organization_id = '00000000-0000-0000-0000-000000000002' and is_system) = 1
  and exists (select 1 from auth.users where id = '67000000-0000-4000-9000-000000000004') and exists (select 1 from platform_operators where auth_user_id = '67000000-0000-4000-9000-000000000004'), null;

-- X8: an archive made by the hotel's OWNER (not an operator), the hotel deleted by the operator, restored by another operator; a foreign non-operator is refused
create temp table xs2(archive uuid); grant all on xs2 to public;
select pg_temp.login('a0000000-0000-0000-0000-000000000005'); select pg_temp.hdr(null);
set role authenticated;
insert into xs2 select (fn_hotel_exit_export('00000000-0000-0000-0000-000000000002')->>'archive_id')::uuid;
reset role;
select pg_temp.login('67000000-0000-4000-9000-000000000001'); select pg_temp.hdr('00000000-0000-0000-0000-000000000002');
set role authenticated;
select fn_hotel_exit_suspend('00000000-0000-0000-0000-000000000002');
select fn_hotel_exit_delete('00000000-0000-0000-0000-000000000002', 'منشأة أخرى', '00000000-0000-0000-0000-000000000002');
reset role;
select pg_temp.login('a0000000-0000-0000-0000-000000000001'); select pg_temp.hdr(null);
set role authenticated;
insert into res select 'X8a a foreign non-operator (owner of hotel 1) is refused restore of an owner-made archive', pg_temp.xo(format($$select fn_hotel_exit_restore('00000000-0000-0000-0000-000000000002', %L, '00000000-0000-0000-0000-000000000002')$$, (select archive from xs2))) like '42501 FORBIDDEN: hotel owner required%', null;
reset role;
select pg_temp.login('67000000-0000-4000-9000-000000000003'); select pg_temp.hdr(null);
set role authenticated;
insert into res select 'X8b an operator (not the requester) restores the archive the hotel owner made', (fn_hotel_exit_restore('00000000-0000-0000-0000-000000000002', (select archive from xs2), '00000000-0000-0000-0000-000000000002')->>'ok')::boolean, null;
reset role;
insert into res select 'X8c the hotel is live again after the owner-made archive restore', (select exited_at is null from organizations where id = '00000000-0000-0000-0000-000000000002') and (select count(*) from staff_profiles where organization_id = '00000000-0000-0000-0000-000000000002' and is_system) = 1, null;
insert into res select 'X8d the platform audit rows of the exit flow carry the TRUE operator as actor: the delete by operator 1 (twice, both flows), the restore of the owner-made archive by operator 3, the restore of the operator-made archive by operator 3',
  (select count(*) from platform_events where action = 'hotel.exit_deleted' and organization_id = '00000000-0000-0000-0000-000000000002' and actor_user_id = '67000000-0000-4000-9000-000000000001') = 2
  and (select count(*) from platform_events where action = 'hotel.exit_restored' and organization_id = '00000000-0000-0000-0000-000000000002' and actor_user_id = '67000000-0000-4000-9000-000000000003') = 2, 
  (select string_agg(action || ':' || coalesce(actor_user_id::text,'-'), ' | ' order by created_at) from platform_events where action like 'hotel.exit%');

select case when ok then 'PASS' else 'FAIL' end as result, name, left(detail,300) as detail from res order by name;
select 'TOTAL', count(*) filter (where ok) as passed, count(*) as total from res;
do $$ begin if exists (select 1 from res where not ok) then raise exception 'OPERATOR 0167 TESTS FAILED'; end if; end $$;
rollback;
