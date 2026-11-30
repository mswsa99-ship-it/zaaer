select pubname,puballtables,pubinsert,pubupdate,pubdelete,pubtruncate from pg_publication where pubname='supabase_realtime';
select pubname,schemaname,tablename from pg_publication_tables where pubname='supabase_realtime' order by schemaname,tablename;
