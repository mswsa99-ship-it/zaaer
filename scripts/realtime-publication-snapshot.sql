-- psql -At -f scripts/realtime-publication-snapshot.sql > publication-restore.sql
-- Capture before 0175 apply. Keep with verified backup. Run after 0175 rollback.
select 'begin;';
select format('alter publication supabase_realtime set (publish = %L);',concat_ws(', ',case when pubinsert then 'insert' end,case when pubupdate then 'update' end,case when pubdelete then 'delete' end,case when pubtruncate then 'truncate' end)) from pg_publication where pubname='supabase_realtime';
-- 0175 only adds known tables, so remove additions absent in the preimage.
select format('alter publication supabase_realtime drop table public.%I;',t) from unnest(array['reservations','rooms','conversations','conversation_messages','human_handoff_tickets','maintenance_tickets','housekeeping_tasks','financial_vouchers','branches']) t
where exists(select 1 from pg_publication where pubname='supabase_realtime') and not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename=t);
select 'commit;';
