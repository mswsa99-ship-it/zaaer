-- 0172 restore-queue pointer registration tests. Self-contained synthetic tenants, rolled back.
-- Convention: PASS|/FAIL| rows + fail-loud end check.
\set ON_ERROR_STOP on
begin;

create temp table res(name text primary key, ok boolean, detail text);

-- two synthetic hotels, one archive each
insert into organizations(id,name_ar) values
  ('fc000000-0000-4000-8000-000000017201','فندق ١٧٢ أ'),('fc000000-0000-4000-8000-000000017202','فندق ١٧٢ ب');
insert into staff_profiles(id,auth_user_id,organization_id,full_name,email,role)
  select ('fc330000-0000-4000-8000-0000000172' || right(o.id::text,2))::uuid,
         ('fc330000-0000-4000-8000-0000000172' || right(o.id::text,2))::uuid,
         o.id, 'المالك', 'owner-0172-' || right(o.id::text,2) || '@test.invalid', 'owner'
    from organizations o where o.id::text like 'fc000000-0000-4000-8000-0000000172%';
insert into hotel_exit_archives(id,organization_id,hotel_name,requested_by,prior_platform_status,table_count,row_count,overall_sha256,manifest)
  select ('fc440000-0000-4000-8000-0000000172' || right(o.id::text,2))::uuid, o.id, o.name_ar,
         ('fc330000-0000-4000-8000-0000000172' || right(o.id::text,2))::uuid, 'active', 1, 1, 'x', '{}'::jsonb
    from organizations o where o.id::text like 'fc000000-0000-4000-8000-0000000172%';

-- 1. the registration itself: one zz_hotel_pointers trigger on the queue table, fn_hotel_pointers, archive_id -> hotel_exit_archives
insert into res
select 'P01 zz_hotel_pointers registered on hotel_exit_restore_jobs with the archive pointer',
       count(*) = 1, coalesce(string_agg(t.tgname, ','), 'none')
from pg_trigger t join pg_class c on c.oid = t.tgrelid
where c.relname = 'hotel_exit_restore_jobs' and c.relnamespace = 'public'::regnamespace
  and t.tgname = 'zz_hotel_pointers' and not t.tgisinternal
  and t.tgfoid = 'public.fn_hotel_pointers()'::regprocedure
  and encode(t.tgargs, 'escape') = 'archive_id\000hotel_exit_archives\000';

-- 2. same-hotel queue row is accepted
insert into hotel_exit_restore_jobs(id,archive_id,organization_id,requested_by,rows_total)
values ('fc550000-0000-4000-8000-000000017201','fc440000-0000-4000-8000-000000017201',
        'fc000000-0000-4000-8000-000000017201','fc330000-0000-4000-8000-000000017201', 1);
insert into res
select 'P02 same-hotel restore job inserts', count(*) = 1, null
from hotel_exit_restore_jobs where archive_id = 'fc440000-0000-4000-8000-000000017201';
-- close it: the one-active-restore index allows no second live row for the pointer probes below
update hotel_exit_restore_jobs set status = 'done', finished_at = now() where id = 'fc550000-0000-4000-8000-000000017201';

-- 3. cross-hotel queue row is refused (HOTEL_MISMATCH): hotel B's job pointing at hotel A's archive
do $$
begin
  insert into hotel_exit_restore_jobs(archive_id,organization_id,requested_by,rows_total)
  values ('fc440000-0000-4000-8000-000000017201','fc000000-0000-4000-8000-000000017202',
          'fc330000-0000-4000-8000-000000017202', 1);
  insert into res values ('P03 cross-hotel restore job refused', false, 'insert succeeded');
exception when foreign_key_violation then
  insert into res values ('P03 cross-hotel restore job refused', sqlerrm like 'HOTEL_MISMATCH%', sqlerrm);
end $$;

-- 4. re-pointing the queued row at another hotel's archive is refused
do $$
begin
  update hotel_exit_restore_jobs set archive_id = 'fc440000-0000-4000-8000-000000017202'
  where id = 'fc550000-0000-4000-8000-000000017201';
  insert into res values ('P04 cross-hotel re-point refused', false, 'update succeeded');
exception when foreign_key_violation then
  insert into res values ('P04 cross-hotel re-point refused', sqlerrm like 'HOTEL_MISMATCH%', sqlerrm);
end $$;

select case when ok then 'PASS' else 'FAIL' end as result, name, left(coalesce(detail,''),110) as detail from res order by ok, name;
select count(*) filter (where ok) as passed, count(*) filter (where ok is not true) as failed from res;
do $$ begin
  if exists (select 1 from res where ok is not true) then raise exception '0172 POINTER TESTS FAILED'; end if;
end $$;
rollback;
