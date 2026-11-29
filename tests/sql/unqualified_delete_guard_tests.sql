-- PostgREST rejects a DELETE without WHERE ("DELETE requires a WHERE clause"). No public function may contain one
-- (static scan of function sources; a function that empties a table says "where true"). Local Postgres lacks that guard, so this is the pre-apply regression.
\set ON_ERROR_STOP on
do $$ declare bad text; begin
  select string_agg(p.proname, ', ' order by p.proname) into bad
    from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname = 'public' and p.prokind = 'f'
     and p.prosrc ~* '(^|[^a-z_])delete[[:space:]]+from[[:space:]]+(only[[:space:]]+)?[a-z_."]+[[:space:]]*(;|$)';
  if bad is not null then raise exception 'UNQUALIFIED DELETE in: %', bad; end if;
  raise notice 'unqualified delete guard: no public function has a bare DELETE';
end $$;
