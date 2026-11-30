-- 0172 hotel exit: register the restore-queue pointer (FS03), the registration 0171 missed.
-- hotel_exit_restore_jobs.archive_id points at hotel_exit_archives. Since 0078 every pointer from one hotel table to
-- another is guarded by fn_hotel_pointers on the pointing table, so a row can never reference another hotel's row;
-- 0102 registered hotel_exit_rows.archive_id the same way. The check is trivially true (the worker writes both rows
-- for the same organization_id) but the registration is the rule: without it FS03 fails and the table is the one
-- unguarded hotel-to-hotel pointer. No data changes; adds one AFTER trigger, exactly the 0102 shape.

do $g$ begin
  if not exists (
    select 1 from pg_constraint c join pg_class t on t.oid = c.conrelid join pg_class f on f.oid = c.confrelid
    where c.contype = 'f' and t.relname = 'hotel_exit_restore_jobs' and f.relname = 'hotel_exit_archives'
      and t.relnamespace = 'public'::regnamespace
  ) then
    raise exception '0172: hotel_exit_restore_jobs.archive_id -> hotel_exit_archives is not the expected post-0171 shape';
  end if;
end $g$;

-- idempotent like 0102: drop any stale registration, then register
drop trigger if exists zz_hotel_pointers on public.hotel_exit_restore_jobs;
create trigger zz_hotel_pointers after insert or update on public.hotel_exit_restore_jobs
  for each row execute function public.fn_hotel_pointers('archive_id', 'hotel_exit_archives');
