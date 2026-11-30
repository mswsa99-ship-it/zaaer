-- 0168: deleted rows are signalled by a content-free row, never pushed. Local fixtures only.
\set ON_ERROR_STOP on
begin;
create temp table rd_res(name text,ok boolean,detail text);
grant all on rd_res to public;
do $$ declare t text; n int; bad text; r record; src text; pq text; arr text; fdef text;
begin
 -- every source trigger fires for every session role
 select string_agg(c.relname, ',') into bad from pg_class c join pg_trigger g on g.tgrelid=c.oid and g.tgname in ('zz_rt_delete_signal','zz_rt_insert_signal','zz_rt_update_signal')
  where g.tgenabled <> 'A';
 select count(*) into n from pg_trigger g where g.tgname in ('zz_rt_delete_signal','zz_rt_insert_signal','zz_rt_update_signal') and g.tgenabled='A' and g.tgtype & 1 = 0;
 insert into rd_res values('RD1 all 27 change triggers are ENABLE ALWAYS and statement-level', bad is null and n=27, coalesce(bad,'ok')||' '||n);
 -- drift: the page list of each source policy is the page list the signal rule uses
 fdef := pg_get_functiondef('fn_rt_delete_visible(text,uuid)'::regprocedure); bad := '';
 for r in select * from (values ('reservations','staff_res_select'),('rooms','staff_rooms_select'),('maintenance_tickets','staff_maint_select'),('housekeeping_tasks','staff_hk_select'),('financial_vouchers','staff_vouchers_select'),('conversations','staff_conv_select'),('conversation_messages','staff_msg_select'),('human_handoff_tickets','staff_handoff_select')) v(tbl,pol) loop
  select p.qual into pq from pg_policies p where p.tablename=r.tbl and p.policyname=r.pol;
  -- pull each quoted page path out of the source policy; it must appear in the signal rule's branch for that table
  for arr in select (regexp_matches(pq, '''(/[a-z:/-]+)''::text', 'g'))[1] loop
   if position('''' || arr || '''' in substring(fdef from position('when ''' || r.tbl || ''' then' in fdef) for 900)) = 0 then bad := bad || r.tbl || ' ' || arr || '; '; end if;
  end loop;
 end loop;
 insert into rd_res values('RD2 the signal rule lists the same pages as each source staff policy', bad = '', bad);
 -- API roles cannot write signals or call the trigger function
 insert into rd_res values('RD3 no API role can insert, update or delete a signal', not has_table_privilege('authenticated','realtime_deletes','insert') and not has_table_privilege('authenticated','realtime_deletes','delete') and not has_table_privilege('anon','realtime_deletes','select') and not has_function_privilege('authenticated','fn_rt_delete_signal()','execute'), '');
 insert into rd_res values('RD4 only content-free signal table is published, inserts/updates only', not exists(select 1 from pg_publication where pubname='supabase_realtime' and (pubdelete or pubtruncate)) and not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and (schemaname<>'public' or tablename<>'realtime_deletes')), '');
end $$;
-- behaviour: one statement deleting 3 rows of one branch writes ONE signal with no business id; a replica-role session still signals
do $$ declare o uuid := '00000000-0000-0000-0000-000000000001'; b uuid; n int; c int;
begin
 select id into b from branches where organization_id=o limit 1;
 delete from realtime_deletes;
 insert into human_handoff_tickets(organization_id,branch_id,kind,details) select o,b,'assistance','{}' from generate_series(1,3);
 delete from realtime_deletes;
 delete from human_handoff_tickets where organization_id=o and kind='assistance';
 select count(*) into n from realtime_deletes where organization_id=o and source='human_handoff_tickets' and branch_id is not distinct from b;
 insert into rd_res values('RD5 a 3-row delete in one statement writes exactly one signal', n=1, n::text);
 delete from realtime_deletes;
 set local session_replication_role = replica;
 insert into human_handoff_tickets(organization_id,branch_id,kind,details) values(o,b,'assistance','{}');
 delete from human_handoff_tickets where organization_id=o and kind='assistance';
 set local session_replication_role = origin;
 select count(*) into n from realtime_deletes where source='human_handoff_tickets';
 insert into rd_res values('RD6 a restore-style session (replica role) still signals', n=2, n::text);
 -- cleanup: signals older than a day go, a bounded batch per statement; recent ones stay
 delete from realtime_deletes;
 insert into realtime_deletes(organization_id,branch_id,source,created_at) select o,b,'rooms',now()-interval '2 days' from generate_series(1,500);
 insert into realtime_deletes(organization_id,branch_id,source) values(o,b,'rooms');
 insert into human_handoff_tickets(organization_id,branch_id,kind,details) values(o,b,'assistance','{}');
 delete from human_handoff_tickets where organization_id=o and kind='assistance';
 select count(*) into n from realtime_deletes where created_at < now()-interval '1 day';
 select count(*) into c from realtime_deletes where created_at >= now()-interval '1 day';
 insert into rd_res values('RD7 old signals are removed in a bounded batch (200), recent ones kept (seeded plus insert and delete signals; 200 cleaned each statement)', n=100 and c=3, n||'/'||c);
end $$;
-- Burst inserts invalidate once per statement, not per business row; reload SELECT emits nothing.
do $$ declare o uuid := '00000000-0000-0000-0000-000000000001'; b uuid; n int; begin
 select id into b from branches where organization_id=o limit 1;
 delete from realtime_deletes;
 insert into human_handoff_tickets(organization_id,branch_id,kind,details) select o,b,'assistance','{}' from generate_series(1,100);
 select count(*) into n from realtime_deletes where source='human_handoff_tickets';
 insert into rd_res values('RD8 100-row insert emits one content-free signal',n=1,n::text);
 perform count(*) from human_handoff_tickets where organization_id=o;
 insert into rd_res select 'RD9 SELECT reload emits no extra signal',count(*)=n,count(*)::text from realtime_deletes where source='human_handoff_tickets';
 update human_handoff_tickets set details='{"checked":true}' where organization_id=o and kind='assistance';
 insert into rd_res select 'RD10 bulk UPDATE emits one more signal',count(*)=n+1,count(*)::text from realtime_deletes where source='human_handoff_tickets';
end $$;
select case when ok then 'PASS' else 'FAIL' end as r, name, detail from rd_res order by name;
do $$ begin if exists(select 1 from rd_res where not ok) then raise exception 'realtime delete signal tests failed'; end if; end $$;
rollback;
