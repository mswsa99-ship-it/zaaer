-- Save output before apply, execute after rollback. Restores exact membership and all flags.
select 'begin;';
select format('alter publication supabase_realtime set (publish = %L);',concat_ws(', ',case when pubinsert then 'insert' end,case when pubupdate then 'update' end,case when pubdelete then 'delete' end,case when pubtruncate then 'truncate' end)) from pg_publication where pubname='supabase_realtime';
select 'do $restore$ declare r record; begin for r in select schemaname,tablename from pg_publication_tables where pubname=''supabase_realtime'' loop execute format(''alter publication supabase_realtime drop table %I.%I'',r.schemaname,r.tablename); end loop; end $restore$;' where exists(select 1 from pg_publication where pubname='supabase_realtime');
select format('alter publication supabase_realtime add table %I.%I;',schemaname,tablename) from pg_publication_tables where pubname='supabase_realtime' order by schemaname,tablename;
select 'commit;';
