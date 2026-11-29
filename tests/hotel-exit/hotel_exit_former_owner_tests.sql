-- =====================================================================
-- 2.12 hotel exit, bounded regression: a demoted former owner and the restore
-- guard. Synthetic hotels 77..0a/0b only. Records OBSERVED code behavior of
-- fn_hotel_exit_* (not a stated policy):
--  * a demoted requester can still call verify (counts only, no data);
--  * a demoted requester cannot export or suspend;
--  * demotion makes the archive stale, so a delete with it is refused;
--  * the former owner's restore is refused (session ended by the suspend).
-- NOT proven here: that a creator holding a REAL session can restore after the
-- delete removed their account (X9.4 in hotel_exit_tests.sql uses a JWT without
-- session_id). That path is an open evidence gap.
-- =====================================================================
\set ON_ERROR_STOP on
begin;
create temp table fo_results(name text, ok boolean, detail text); grant all on fo_results to public;
create or replace function fo_rec(p_name text, p_ok boolean, p_detail text default null) returns void
language sql security definer as $$ insert into fo_results values (p_name, p_ok, p_detail) $$;
 create temp table fo_ctx(k text, v uuid); grant all on fo_ctx to public;

create or replace function lg(p_uid uuid, p_sess uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', coalesce(p_uid::text,''), false);
  perform set_config('request.jwt.claims', case when p_uid is null then '{}' else
    json_build_object('sub', p_uid) ::jsonb::text end, false);
  if p_sess is not null then
    perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'session_id', p_sess)::text, false);
    perform set_config('request.jwt.claim.session_id', p_sess::text, false);
  end if;
end $$;
insert into organizations(id,name_ar,guest_slug) values ('77000000-0000-0000-0000-00000000000a','فندق ف','fo-x'),('77000000-0000-0000-0000-00000000000b','فندق ي','fo-y');
insert into branches(id,organization_id,name_ar) values ('77000000-0000-0000-0000-0000000000a1','77000000-0000-0000-0000-00000000000a','ف1'),('77000000-0000-0000-0000-0000000000b1','77000000-0000-0000-0000-00000000000b','ي1');
insert into auth.users(id,email) values ('a7000000-0000-0000-0000-000000000001','fo-a1@t.local'),('a7000000-0000-0000-0000-000000000002','fo-a2@t.local'),('a7000000-0000-0000-0000-000000000003','fo-a3@t.local');
-- A1: owner of X (creator) and also staff of Y (so the account survives X's deletion). A2: second owner of X. A3: owner of X, sole-hotel account (control).
insert into staff_profiles(id,auth_user_id,organization_id,full_name,email,role) values
 ('77000000-0000-0000-0000-0000000000a1','a7000000-0000-0000-0000-000000000001','77000000-0000-0000-0000-00000000000a','A1','fo-a1@t.local','owner'),
 ('77000000-0000-0000-0000-0000000000a2','a7000000-0000-0000-0000-000000000002','77000000-0000-0000-0000-00000000000a','A2','fo-a2@t.local','owner');
insert into branch_memberships(staff_id,branch_id) values ('77000000-0000-0000-0000-0000000000a1','77000000-0000-0000-0000-0000000000a1'),('77000000-0000-0000-0000-0000000000a2','77000000-0000-0000-0000-0000000000a1');
insert into auth.sessions(id,user_id,not_after) values ('b7000000-0000-0000-0000-000000000001','a7000000-0000-0000-0000-000000000001',now()+interval '1 hour'),('b7000000-0000-0000-0000-000000000002','a7000000-0000-0000-0000-000000000002',now()+interval '1 hour');
-- A1 exports
select lg('a7000000-0000-0000-0000-000000000001','b7000000-0000-0000-0000-000000000001');
set role authenticated;
select (fn_hotel_exit_export('77000000-0000-0000-0000-00000000000a')->>'archive_id') as aid \gset
reset role;
insert into fo_ctx values('a1', :'aid');

-- A2 (another owner) demotes A1 in X (A1 loses owner role), then suspends and deletes using A1's archive
-- A1 is removed from the hotel staff (row deleted) by the remaining owner, before the hotel is deleted
update staff_profiles set role='manager' where id='77000000-0000-0000-0000-0000000000a1';
-- former owner A1 tries verify and export while demoted
select lg('a7000000-0000-0000-0000-000000000001','b7000000-0000-0000-0000-000000000001');
set role authenticated;
do $$ declare r jsonb; e text; begin
  begin r := fn_hotel_exit_verify((select v from fo_ctx where k='a1')); perform fo_rec('FO1 demoted requester verify returns counts only (observed)', (r->>'ok')='false' and not (r ? 'rows') , r::text); exception when others then perform fo_rec('FO1 demoted requester verify returns counts only (observed)', false, sqlerrm); end;
  begin perform fn_hotel_exit_export('77000000-0000-0000-0000-00000000000a'); perform fo_rec('FO2 demoted requester export refused', false, 'allowed'); exception when others then perform fo_rec('FO2 demoted requester export refused', sqlerrm like 'FORBIDDEN%', sqlerrm); end;
  begin perform fn_hotel_exit_suspend('77000000-0000-0000-0000-00000000000a'); perform fo_rec('FO3 demoted requester suspend refused', false, 'allowed'); exception when others then perform fo_rec('FO3 demoted requester suspend refused', sqlerrm like 'FORBIDDEN%', sqlerrm); end;
end $$;
reset role;
select lg('a7000000-0000-0000-0000-000000000002','b7000000-0000-0000-0000-000000000002');
set role authenticated;
do $$ declare r jsonb; begin r := fn_hotel_exit_suspend('77000000-0000-0000-0000-00000000000a'); perform fo_rec('FO4 remaining owner suspends', (r->>'ok')='true', r::text); exception when others then perform fo_rec('FO4 remaining owner suspends', false, sqlerrm); end $$;
reset role;
insert into auth.sessions(id,user_id,not_after) values ('b7000000-0000-0000-0000-000000000022','a7000000-0000-0000-0000-000000000002',now()+interval '1 hour');
select lg('a7000000-0000-0000-0000-000000000002','b7000000-0000-0000-0000-000000000022');
set role authenticated;
do $$ declare r jsonb; begin r := fn_hotel_exit_delete('77000000-0000-0000-0000-00000000000a','فندق ف','77000000-0000-0000-0000-00000000000a'); perform fo_rec('FO5 delete with the demoted creator archive is refused as stale', false, 'allowed'); exception when others then perform fo_rec('FO5 delete with the demoted creator archive is refused as stale', sqlerrm like '%export_stale%', sqlerrm); end $$;
reset role;
-- former owner A1 (account survived via Y), valid session, tries restore
select lg('a7000000-0000-0000-0000-000000000001','b7000000-0000-0000-0000-000000000001');
set role authenticated;
do $$ declare r jsonb; begin
  r := fn_hotel_exit_restore('77000000-0000-0000-0000-00000000000a',(select v from fo_ctx where k='a1'),'77000000-0000-0000-0000-00000000000a');
  perform fo_rec('FO6 former owner restore refused', false, 'allowed');
exception when others then perform fo_rec('FO6 former owner restore refused', sqlerrm like 'FORBIDDEN%', sqlerrm); end $$;
reset role;

insert into fo_results select 'FO7 the demoted account keeps its manager role (nothing was restored)', (select role from staff_profiles where id='77000000-0000-0000-0000-0000000000a1')='manager', null;
select case when ok then 'PASS' else 'FAIL' end as result, name, case when ok then null else detail end as detail from fo_results order by name;
do $$ begin
  if exists (select 1 from fo_results where ok is not true) then raise exception 'HOTEL EXIT FORMER OWNER TESTS FAILED'; end if;
  if (select count(*) from fo_results) < 7 then raise exception 'HOTEL EXIT FORMER OWNER TESTS INCOMPLETE'; end if;
end $$;
rollback;
