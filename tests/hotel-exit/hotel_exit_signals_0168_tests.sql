-- 0168 / X1: hotel exit with delete signals present. A signal is ephemeral: it is not in the archive, an unrelated hotel's delete (which cleans expired signals
-- of any hotel) cannot make an export stale, and the exit removes the hotel's own signals before the tombstone. Synthetic hotels only.
\set ON_ERROR_STOP on
begin;
create temp table sx_res(name text, ok boolean, detail text);
grant all on sx_res to public;
create or replace function sx_login(p_uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', coalesce(p_uid::text, ''), false);
  perform set_config('request.jwt.claims', case when p_uid is null then '{}' else json_build_object('sub', p_uid)::text end, false);
end $$;
insert into auth.users(id,email) values('b0000000-0000-0000-0000-0000000000b1','sx-owner@t.local');
insert into organizations(id,name_ar,guest_slug) values('b1000000-0000-0000-0000-0000000000b1','فندق س','sx-hotel');
insert into branches(id,organization_id,name_ar) values('b2000000-0000-0000-0000-0000000000b1','b1000000-0000-0000-0000-0000000000b1','فرع س');
insert into staff_profiles(auth_user_id,organization_id,full_name,email,role,is_active) values('b0000000-0000-0000-0000-0000000000b1','b1000000-0000-0000-0000-0000000000b1','owner x','sx-owner@t.local','owner',true);
insert into branch_memberships(staff_id,branch_id) select id,'b2000000-0000-0000-0000-0000000000b1' from staff_profiles where auth_user_id='b0000000-0000-0000-0000-0000000000b1';
insert into human_handoff_tickets(organization_id,branch_id,kind,details) select 'b1000000-0000-0000-0000-0000000000b1','b2000000-0000-0000-0000-0000000000b1','assistance','{}' from generate_series(1,2);
delete from realtime_deletes;
insert into realtime_deletes(organization_id,branch_id,source,created_at) select 'b1000000-0000-0000-0000-0000000000b1',null,'rooms',now()-interval '2 days' from generate_series(1,5);
insert into realtime_deletes(organization_id,branch_id,source) select 'b1000000-0000-0000-0000-0000000000b1',null,'rooms' from generate_series(1,2);
select sx_login('b0000000-0000-0000-0000-0000000000b1');
do $$ declare ex jsonb; v jsonb; o uuid := 'b1000000-0000-0000-0000-0000000000b1'; arch uuid; n int; r jsonb;
begin
 insert into sx_res values('SX1 the exit catalog leaves out realtime_deletes (ephemeral), so an archive made before 0168 stays valid',
   not exists(select 1 from fn_hotel_exit_tables() where table_name='realtime_deletes'), '');
 ex := fn_hotel_exit_export(o);
 select id into arch from hotel_exit_archives where organization_id=o order by requested_at desc limit 1;
 insert into sx_res values('SX2 the manifest carries no realtime_deletes entry', not ((select manifest->'tables' from hotel_exit_archives where id=arch) ? 'realtime_deletes'), '');
 -- another hotel's ordinary delete cleans the expired signals of ANY hotel
 insert into human_handoff_tickets(organization_id,branch_id,kind,details) values('00000000-0000-0000-0000-000000000001',null,'assistance','{}');
 delete from human_handoff_tickets where organization_id='00000000-0000-0000-0000-000000000001';
 select count(*) into n from realtime_deletes where organization_id=o and created_at < now()-interval '1 day';
 insert into sx_res values('SX3 the unrelated delete did clean expired signals of this hotel (the interference the export must survive)', n < 5, n::text);
 v := fn_hotel_exit_verify(arch);
 insert into sx_res values('SX4 verify stays ok after the unrelated cleanup', (v->>'ok')::boolean, v::text);
 perform fn_hotel_exit_suspend(o);
 r := fn_hotel_exit_delete(o,'فندق س',o::text);
 insert into sx_res values('SX5 the exit succeeds with signals present', (r->>'ok')::boolean, left(r::text,160));
 select count(*) into n from realtime_deletes where organization_id=o;
 insert into sx_res values('SX6 the hotel''s own signals are gone after the exit (the tombstone keeps none)', n = 0, n::text);
 insert into sx_res values('SX7 the exit flag is back to off after the exit', coalesce(current_setting('app.hotel_exit',true),'') in ('','off'), coalesce(current_setting('app.hotel_exit',true),'null'));
 insert into human_handoff_tickets(organization_id,branch_id,kind,details) values('00000000-0000-0000-0000-000000000001',null,'assistance','{}');
 select count(*) into n from realtime_deletes;
 delete from human_handoff_tickets where organization_id='00000000-0000-0000-0000-000000000001';
 insert into sx_res values('SX8 an ordinary delete after the exit still signals', (select count(*) from realtime_deletes) = n + 1, '');
 -- restore: the signals are not part of the archive; the restore succeeds and brings none back
 perform sx_login('b0000000-0000-0000-0000-0000000000b1');
end $$;
select case when ok then 'PASS' else 'FAIL' end as result, name, case when ok then null else detail end as detail from sx_res order by name;
do $$ begin
 if exists (select 1 from sx_res where ok is not true) then raise exception 'HOTEL EXIT SIGNAL TESTS FAILED'; end if;
 if (select count(*) from sx_res) < 8 then raise exception 'HOTEL EXIT SIGNAL TESTS INCOMPLETE'; end if;
end $$;
rollback;
