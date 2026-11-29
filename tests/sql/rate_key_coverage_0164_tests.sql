-- =====================================================================
-- Branch-key coverage gate (0164): every writer of a branch's rate rows holds the one branch key, and the four backstop triggers exist.
-- Cooperative design: this is a TRIPWIRE for the common regression (a new plain INSERT/UPDATE/DELETE on the rate tables without the key,
-- a dropped or disabled trigger, a lost key line, a 32-bit key). It does not see dynamic SQL, quoted names, MERGE or TRUNCATE; a green
-- gate is never proof the writer inventory is complete (README note in the migration header).
-- NEGATIVE CONTROLS below prove the gate fails when a trigger is missing, a key line is lost, and a plain writer appears.
-- Runs on the throwaway database after all migrations; every control is rolled back in its own subtransaction.
-- =====================================================================
\set ON_ERROR_STOP off
create temp table test_results(name text, ok boolean, detail text);
grant all on test_results to public;
create or replace function t_record(p_name text, p_ok boolean, p_detail text default null) returns void language sql as $$
  insert into test_results values (p_name, p_ok, p_detail);
$$;
create or replace function t_rate_key_gate() returns text language plpgsql as $$
declare v text := ''; r record; n int; w text;
begin
  -- 1) the four triggers: right table, right function, enabled, row-level BEFORE, right events (and the category UPDATE one carries a WHEN clause)
  for r in select * from (values
      ('rate_calendar', 'aa_rate_branch_key', 31, false), ('rate_restrictions', 'aa_rate_branch_key', 31, false),
      ('room_categories', 'aa_category_scope_key_upd', 19, true), ('room_categories', 'aa_category_scope_key_insdel', 15, false)) x(rel, trg, typ, has_when) loop
    select count(*) into n from pg_trigger t join pg_class c on c.oid = t.tgrelid join pg_proc p on p.oid = t.tgfoid
     where c.relname = r.rel and c.relnamespace = 'public'::regnamespace and t.tgname = r.trg and t.tgenabled = 'O' and not t.tgisinternal
       and p.proname = 'fn_rate_row_branch_key' and (t.tgtype & 31) = (r.typ & 31) and (t.tgqual is not null) = r.has_when;
    if n <> 1 then v := v || 'trigger ' || r.rel || '.' || r.trg || ' missing, disabled or changed; '; end if;
  end loop;
  if has_function_privilege('anon','public.fn_rate_row_branch_key()','execute') or has_function_privilege('authenticated','public.fn_rate_row_branch_key()','execute') then v := v || 'trigger function executable by client roles; '; end if;
  -- 2) the five functions that must take the key: 64-bit form only
  for r in select unnest(array['fn_rate_calendar_set','fn_rate_restrictions_set','fn_season_apply','fn_admin_upsert_room_category','fn_admin_archive_definition','fn_rate_row_branch_key']) as f loop
    select count(*) into n from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = r.f
       and p.prosrc like '%pg_advisory_xact_lock(hashtextextended(''rate_write:''%' and p.prosrc not like '%hashtext(%';
    if n < 1 then v := v || 'function ' || r.f || ' lost the 64-bit branch key; '; end if;
  end loop;
  -- 3) plain writers of the two rate tables without the key (the common regression shape)
  select string_agg(p.proname, ', ' order by p.proname) into w from pg_proc p
   where p.pronamespace = 'public'::regnamespace
     and (p.prosrc ~* 'insert\s+into\s+(public\.)?rate_calendar[[:>:]]' or p.prosrc ~* 'update\s+(public\.)?rate_calendar[[:>:]]' or p.prosrc ~* 'delete\s+from\s+(public\.)?rate_calendar[[:>:]]'
       or p.prosrc ~* 'insert\s+into\s+(public\.)?rate_restrictions[[:>:]]' or p.prosrc ~* 'update\s+(public\.)?rate_restrictions[[:>:]]' or p.prosrc ~* 'delete\s+from\s+(public\.)?rate_restrictions[[:>:]]')
     and p.prosrc not like '%rate_write:%' and p.proname not like 't\_%';
  if w is not null then v := v || 'writers without the key: ' || w || '; '; end if;
  return v;
end $$;

-- positive: the real database passes
do $$ declare g text := t_rate_key_gate(); begin perform t_record('CK1 gate passes on the migrated database', g = '', g); end $$;

-- negative control 1: a dropped rate_calendar trigger is reported
do $$ declare g text; ok boolean := false; gg text; begin
  begin
    drop trigger aa_rate_branch_key on rate_calendar;
    g := t_rate_key_gate();
    ok := (g like '%rate_calendar.aa_rate_branch_key%'); gg := g;
    raise exception 'rollback control';
  exception when raise_exception then null; end;
  perform t_record('CK2 negative: dropped rate_calendar trigger fails the gate', ok, gg);
end $$;
-- negative control 2: a dropped category UPDATE trigger and a disabled insert/delete trigger are reported
do $$ declare g text; ok boolean := false; gg text; begin
  begin
    drop trigger aa_category_scope_key_upd on room_categories;
    alter table room_categories disable trigger aa_category_scope_key_insdel;
    g := t_rate_key_gate();
    ok := (g like '%aa_category_scope_key_upd%' and g like '%aa_category_scope_key_insdel%'); gg := g;
    raise exception 'rollback control';
  exception when raise_exception then null; end;
  perform t_record('CK3 negative: dropped/disabled category triggers fail the gate', ok, gg);
end $$;
-- negative control 3: the key line removed from the calendar RPC (body rewritten from the live definition) is reported
do $$ declare g text; d text; ok boolean := false; gg text; begin
  begin
    d := regexp_replace(pg_get_functiondef('public.fn_rate_calendar_set(jsonb)'::regprocedure), 'perform pg_advisory_xact_lock\(hashtextextended\([^;]*;', 'null;');
    execute d;
    g := t_rate_key_gate();
    ok := (g like '%fn_rate_calendar_set%'); gg := g;
    raise exception 'rollback control';
  exception when raise_exception then null; end;
  perform t_record('CK4 negative: calendar RPC without the key fails the gate', ok, gg);
end $$;
-- negative control 4: the old 32-bit key form is reported
do $$ declare g text; d text; ok boolean := false; gg text; begin
  begin
    d := replace(pg_get_functiondef('public.fn_rate_restrictions_set(jsonb)'::regprocedure), 'hashtextextended(''rate_write:'' || v_branch::text, 9902)', 'hashtext(''rate_write:'' || v_branch::text)');
    execute d;
    g := t_rate_key_gate();
    ok := (g like '%fn_rate_restrictions_set%'); gg := g;
    raise exception 'rollback control';
  exception when raise_exception then null; end;
  perform t_record('CK5 negative: 32-bit key form fails the gate', ok, gg);
end $$;
-- negative control 5: a new plain writer without the key is reported
do $$ declare g text; ok boolean := false; gg text; begin
  begin
    execute 'create function fn_zz_plain_rate_writer() returns void language plpgsql as $f$ begin delete from rate_calendar where false; end $f$';
    g := t_rate_key_gate();
    ok := (g like '%fn_zz_plain_rate_writer%'); gg := g;
    raise exception 'rollback control';
  exception when raise_exception then null; end;
  perform t_record('CK6 negative: a plain rate_calendar writer fails the gate', ok, gg);
end $$;
-- the controls changed nothing: the gate passes again
do $$ declare g text := t_rate_key_gate(); begin perform t_record('CK7 gate passes again after the controls rolled back', g = '', g); end $$;

select case when ok then 'PASS' else 'FAIL' end as result, name, left(coalesce(detail,''),150) as detail from test_results order by ok, name;
\set ON_ERROR_STOP on
do $$ begin
  if (select count(*) from test_results) < 7 then raise exception 'RATE KEY COVERAGE TESTS INCOMPLETE: % of 7 checks ran', (select count(*) from test_results); end if;
  if exists (select 1 from test_results where ok is not true) then raise exception 'RATE KEY COVERAGE TESTS FAILED'; end if;
end $$;
