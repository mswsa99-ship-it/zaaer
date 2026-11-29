-- =====================================================================
-- 2.12 hotel exit, bounded regression: the creator holding a REAL session
-- (auth.sessions row + session_id claim) through export, suspend and delete,
-- then restore. Synthetic hotel 78..0a only. Records OBSERVED code behavior:
--  * the creator can export, suspend and delete with a real session;
--  * delete removes the creator's account and every session (sole-hotel account), after a second sign-in that follows the suspend;
--  * restore with that (now ended) real session is refused: session ended;
--  * the hotel stays exited, nothing is restored.
-- Consequence recorded, not judged: X9.4 (hotel_exit_tests.sql) restores with a JWT
-- WITHOUT session_id; a real session cannot exist for a deleted account, so the
-- creator route needs the account to be recreated by an operator first.
-- =====================================================================
\set ON_ERROR_STOP on
begin;
create temp table fc_results(name text, ok boolean, detail text); grant all on fc_results to public;
create temp table fc_ctx(v uuid); grant all on fc_ctx to public;
create or replace function fc_rec(p_name text, p_ok boolean, p_detail text default null) returns void
language sql security definer as $$ insert into fc_results values (p_name, p_ok, p_detail) $$;
create or replace function fc_login(p_uid uuid, p_sess uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', p_uid::text, false);
  perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'session_id', p_sess)::text, false);
  perform set_config('request.jwt.claim.session_id', p_sess::text, false);
end $$;
insert into organizations(id,name_ar,guest_slug) values ('78000000-0000-0000-0000-00000000000a','فندق ك','fo-cx');
insert into branches(id,organization_id,name_ar) values ('78000000-0000-0000-0000-0000000000a1','78000000-0000-0000-0000-00000000000a','ك1');
insert into auth.users(id,email) values ('a8000000-0000-0000-0000-000000000001','fo-c1@t.local');
insert into staff_profiles(id,auth_user_id,organization_id,full_name,email,role) values
 ('78000000-0000-0000-0000-0000000000a1','a8000000-0000-0000-0000-000000000001','78000000-0000-0000-0000-00000000000a','C1','fo-c1@t.local','owner');
insert into branch_memberships(staff_id,branch_id) values ('78000000-0000-0000-0000-0000000000a1','78000000-0000-0000-0000-0000000000a1');
insert into auth.sessions(id,user_id,not_after) values ('b8000000-0000-0000-0000-000000000001','a8000000-0000-0000-0000-000000000001',now()+interval '1 hour');
select fc_login('a8000000-0000-0000-0000-000000000001','b8000000-0000-0000-0000-000000000001');
set role authenticated;
do $$ declare r jsonb; begin
  r := fn_hotel_exit_export('78000000-0000-0000-0000-00000000000a');
  insert into fc_ctx values ((r->>'archive_id')::uuid);
  perform fc_rec('FC1 creator with a real session exports', (r->>'archive_id') is not null, r::text);
exception when others then perform fc_rec('FC1 creator with a real session exports', false, sqlerrm); end $$;
do $$ declare r jsonb; begin r := fn_hotel_exit_suspend('78000000-0000-0000-0000-00000000000a'); perform fc_rec('FC2 creator with a real session suspends', (r->>'ok')='true', r::text);
exception when others then perform fc_rec('FC2 creator with a real session suspends', false, sqlerrm); end $$;
reset role;
-- suspend ends the staff sessions (including this one): the creator signs in again before deleting
insert into fc_results select 'FC2b suspend ended the creator first session', not exists(select 1 from auth.sessions where id='b8000000-0000-0000-0000-000000000001' and (not_after is null or not_after > now())), null;
insert into auth.sessions(id,user_id,not_after) values ('b8000000-0000-0000-0000-000000000002','a8000000-0000-0000-0000-000000000001',now()+interval '1 hour');
select fc_login('a8000000-0000-0000-0000-000000000001','b8000000-0000-0000-0000-000000000002');
set role authenticated;
do $$ declare r jsonb; begin r := fn_hotel_exit_delete('78000000-0000-0000-0000-00000000000a','فندق ك','78000000-0000-0000-0000-00000000000a'); perform fc_rec('FC3 creator with a real session deletes', (r->>'ok')='true', r::text);
exception when others then perform fc_rec('FC3 creator with a real session deletes', false, sqlerrm); end $$;
reset role;
insert into fc_results select 'FC4 delete removed the creator account and every session',
  not exists(select 1 from auth.users where id='a8000000-0000-0000-0000-000000000001')
  and not exists(select 1 from auth.sessions where user_id='a8000000-0000-0000-0000-000000000001'), null;
select fc_login('a8000000-0000-0000-0000-000000000001','b8000000-0000-0000-0000-000000000002');
set role authenticated;
do $$ declare r jsonb; begin r := fn_hotel_exit_restore('78000000-0000-0000-0000-00000000000a',(select v from fc_ctx),'78000000-0000-0000-0000-00000000000a');
  perform fc_rec('FC5 restore with the creator real (deleted) session is refused', false, 'allowed');
exception when others then perform fc_rec('FC5 restore with the creator real (deleted) session is refused', sqlerrm like '%session ended%', sqlerrm); end $$;
reset role;
insert into fc_results select 'FC6 the hotel stays exited after the refused restore',
  (select exited_at is not null from organizations where id='78000000-0000-0000-0000-00000000000a')
  and not exists(select 1 from staff_profiles where id='78000000-0000-0000-0000-0000000000a1'), null;
select case when ok then 'PASS' else 'FAIL' end as result, name, case when ok then null else detail end as detail from fc_results order by name;
do $$ begin
  if exists (select 1 from fc_results where ok is not true) then raise exception 'HOTEL EXIT CREATOR RESTORE TESTS FAILED'; end if;
  if (select count(*) from fc_results) < 6 then raise exception 'HOTEL EXIT CREATOR RESTORE TESTS INCOMPLETE'; end if;
end $$;
rollback;
