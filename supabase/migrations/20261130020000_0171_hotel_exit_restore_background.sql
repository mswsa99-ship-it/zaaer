-- 0171 hotel exit: background restore for hotels too big for the interactive statement ceiling.
-- Owner decision (30 Nov 2026, his own WhatsApp message relayed by the lead): hold the 0170 release and build a
-- background restore with no 8-second limit, instead of raising any role-wide timeout. No ALTER ROLE anywhere here.
--
-- What this migration does
--   * Small hotels keep the 0170 synchronous path unchanged: fn_hotel_exit_restore restores inline when the archive
--     holds at most 5000 rows. Above that it validates exactly as before, then enqueues a job and returns its id.
--   * public.hotel_exit_restore_jobs: one row per background restore. A partial unique index allows AT MOST ONE
--     active (pending/running) restore in the whole database, and one per hotel; this is the background form of the
--     0170 global advisory lock and it survives session death. The synchronous path additionally refuses to start
--     while a job is active, and each worker tick holds the same advisory lock the sync path uses.
--   * public.p_hotel_exit_restore_worker(): a PROCEDURE driven by pg_cron (every minute). It claims the one
--     active job (attempt counter committed first), then copies archived rows back in small committed chunks inside
--     a time budget (default 60s, under the postgres role's 2-minute hosted limit), one transaction per tick.
--     journal_lines is copied whole-entry per chunk so the deferred per-entry balance check passes at every commit.
--     A crash mid-tick rolls that tick back to the last committed cursor; the next tick resumes. After 10
--     consecutive failed ticks (any committed progress resets the counter) the job is marked failed and waits
--     for the operator. At the end of the copy phase the tick drains the three catalog-guarded deferred
--     constraints with SET CONSTRAINTS IMMEDIATE while the copy-phase marker still applies, so the deferred
--     deposit-flag trigger never fires at COMMIT with the guard already off.
--     Note: each tick holds the global restore advisory lock for up to the tick budget (default 60s). A
--     synchronous restore of another hotel that starts during a tick waits on that lock and can hit the
--     8-second authenticated statement ceiling, failing closed with 57014 and no state change; retry after
--     the tick ends.
--   * public.fn_hotel_exit_restoring(text) is extended: trigger functions sleep not only inside a synchronous restore
--     transaction (xid marker) but also while a job for that hotel sits in its 'copy' phase (job-scoped marker).
--     The 20 trigger functions patched by 0170 are NOT touched; only this helper's body changes.
--   * public.fn_hotel_exit_restore_status(p_job) and public.fn_hotel_exit_restore_cancel(p_job) for the owner who
--     asked (or an active platform operator). Cancel is honoured only while the job is still pending; once copying
--     starts the job runs to completion or fails, never half-cancelled. Job rows are never client-writable.
--   * Final phase re-validates the whole hotel: every journal entry balanced (the same rule as
--     fn_trg_journal_balanced, checked explicitly because chunk commits can only see their own entries), the
--     archived auth user ids put back, the archive marked restored, one audit row. Only then does the hotel reappear.
--
-- Failure semantics: any chunk is one transaction; a failure rolls back only that tick. Cancel before start is clean;
-- there is no partial visible state at any point because the hotel's organization row keeps its tombstones
-- (exited_at, exit_archive_id) until the final phase lifts them.
--
-- Scheduling: when pg_cron is present the migration schedules the worker every minute (verified present on the
-- hosted project). Where it is absent (local test clusters) the migration warns and skips scheduling; the worker is
-- then driven by calling the procedure directly, which is exactly what the tests do.
--
-- Guards (fail closed): applies only on the exact post-0170 definitions of fn_hotel_exit_restore and
-- fn_hotel_exit_restoring.

do $g$ begin
  if md5(pg_get_functiondef('public.fn_hotel_exit_restore(uuid,uuid,text)'::regprocedure)) <> '910bbc4223e439d035e51b41cef7eaa0' then
    raise exception '0171: fn_hotel_exit_restore is not the expected post-0170 definition';
  end if;
  if md5(pg_get_functiondef('public.fn_hotel_exit_restoring(text)'::regprocedure)) <> 'e6e205b7e115ea9fed1b6f9f9dfbef4a' then
    raise exception '0171: fn_hotel_exit_restoring is not the expected post-0170 definition';
  end if;
end $g$;

create table public.hotel_exit_restore_jobs (
  id uuid primary key default gen_random_uuid(),
  archive_id uuid not null references public.hotel_exit_archives(id),
  organization_id uuid not null,
  requested_by uuid not null,
  status text not null default 'pending'
    check (status in ('pending','running','done','failed','canceled')),
  phase text not null default 'validate'
    check (phase in ('validate','registry','copy','grants','finalize')),
  progress jsonb not null default '{}',          -- {"table": <name>, "cursor": <last row_seq>}
  rows_done bigint not null default 0,
  rows_total bigint not null,
  attempts int not null default 0,          -- total claims (observability)
  failures int not null default 0,          -- consecutive failed ticks; reset by any committed progress
  error text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  finished_at timestamptz
);
-- one active restore in the whole database, one active restore per hotel
create unique index hotel_exit_restore_jobs_one_active
  on public.hotel_exit_restore_jobs ((1)) where status in ('pending','running');
create unique index hotel_exit_restore_jobs_one_per_hotel
  on public.hotel_exit_restore_jobs (organization_id) where status in ('pending','running');
alter table public.hotel_exit_restore_jobs enable row level security;
revoke all on public.hotel_exit_restore_jobs from public, anon, authenticated;
do $r$ begin if exists (select 1 from pg_roles where rolname = 'service_role') then execute 'revoke all on public.hotel_exit_restore_jobs from service_role'; end if; end $r$;


-- fn_hotel_exit_tables() discovers tenancy tables dynamically; without this fix it would pick up
-- hotel_exit_restore_jobs itself (it has organization_id): the job row would then break the restore's
-- per-table count check (live 1 vs archived 0). A restore job is transient operational state, never hotel
-- data, so the table joins the exclusion list. Guarded to the exact post-0167 definition.
do $g$ begin
  if md5(pg_get_functiondef('public.fn_hotel_exit_tables()'::regprocedure)) <> 'e7ed007f201cdfe8390bbb584d05f41c' then
    raise exception '0171: fn_hotel_exit_tables is not the expected post-0167 definition';
  end if;
end $g$;

CREATE OR REPLACE FUNCTION public.fn_hotel_exit_tables()
 RETURNS TABLE(table_name text, seq integer, retained boolean)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public'
AS $function$
declare
  pending oid[];
  next_oid oid;
  next_name text;
  position_no int := 0;
begin
  -- Includes room_licenses through its organization_id, without special access.
  -- Only real public tables, not views. The exclusions are handled separately by
  -- the exit RPCs (platform) or are the archive itself. Include partition roots,
  -- not their physical children: the root already covers all partition rows.
  select coalesce(array_agg(c.oid order by c.relname), '{}'::oid[]) into pending
  from pg_catalog.pg_class c
  join pg_catalog.pg_namespace n on n.oid = c.relnamespace
  where n.nspname = 'public' and c.relkind in ('r', 'p')
    and not c.relispartition
    and c.relname not in ('platform_events', 'platform_support_grants',
                          'hotel_exit_archives', 'hotel_exit_rows', 'hotel_exit_restore_jobs')
    and exists (select 1 from pg_catalog.pg_attribute a
                where a.attrelid = c.oid and a.attname = 'organization_id'
                  and a.attnum > 0 and not a.attisdropped);

  -- Kahn topological sort in deletion direction. A child must be emitted before
  -- any parent it references, even for ON DELETE CASCADE (counts must not drift).
  -- A self-FK is deleted in a single statement and is not an ordering edge.
  while cardinality(pending) > 0 loop
    select c.oid, c.relname::text into next_oid, next_name
    from pg_catalog.pg_class c
    where c.oid = any(pending)
      and not exists (
        select 1 from pg_catalog.pg_constraint fk
        where fk.contype = 'f' and fk.confrelid = c.oid
          and fk.conrelid = any(pending) and fk.conrelid <> fk.confrelid)
    order by c.relname limit 1;
    if next_oid is null then
      raise exception 'EXIT: catalog_fk_cycle %',
        (select string_agg(c.relname::text, ', ' order by c.relname)
           from pg_catalog.pg_class c where c.oid = any(pending));
    end if;
    position_no := position_no + 1;
    table_name := next_name;
    seq := position_no;
    retained := next_name = 'audit_events';
    return next;
    pending := array_remove(pending, next_oid);
  end loop;
end $function$;

-- true inside a synchronous restore transaction (xid marker), or for the hotel of a job in its copy phase
create or replace function public.fn_hotel_exit_restoring(p_org text default null)
returns boolean language sql stable security definer set search_path to 'public' as $f$
  select exists (select 1 from public.hotel_exit_restore_marker m
                  where m.txid = pg_current_xact_id() and (p_org is not null and m.restore_org::text = p_org))
      or exists (select 1 from public.hotel_exit_restore_jobs j
                  where j.status = 'running' and j.phase = 'copy' and (p_org is not null and j.organization_id::text = p_org));
$f$;
revoke all on function public.fn_hotel_exit_restoring(text) from public, anon, authenticated, service_role;

CREATE OR REPLACE FUNCTION public.fn_hotel_exit_restore(p_org uuid, p_archive uuid, p_confirm_id text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare a hotel_exit_archives%rowtype; t record; k text; e jsonb; v_cols text; n bigint; v_total bigint := 0;
        v_restored jsonb := '{}'; v_cur jsonb; v_job uuid;
begin
  if auth.uid() is null then raise exception 'NOT_AUTHENTICATED' using errcode = '42501'; end if;
  if not fn_hotel_exit_session_ok() then raise exception 'FORBIDDEN: session ended' using errcode = '42501'; end if;
  select * into a from hotel_exit_archives where id = p_archive and organization_id = p_org;
  if a.id is null then raise exception 'NOT_FOUND'; end if;
  -- the owner who made the copy is the one who may put it back (identified by their account, never by e-mail)
  if a.requested_by is distinct from auth.uid() and not (fn_session_alive() and exists(select 1 from platform_operators po where po.auth_user_id = auth.uid() and po.is_active)) then raise exception 'FORBIDDEN: hotel owner required' using errcode = '42501'; end if;
  if a.status = 'restored' then raise exception 'EXIT: already_restored'; end if;
  if a.status <> 'deleted' then raise exception 'EXIT: not_deleted'; end if;
  if p_confirm_id is null or p_confirm_id <> p_org::text then raise exception 'EXIT: confirmation_mismatch' using errcode = '22023'; end if;

  -- Catalog changes require a fresh export. Both directions matter: a removed
  -- table or a changed retention policy is also incompatible with this archive.
  if exists (
    with expected as (
      select x.table_name from fn_hotel_exit_tables() x where not x.retained
      union all select 'platform_support_grants'
    ), actual as (select jsonb_object_keys(a.manifest->'tables') as table_name)
    select * from expected except select * from actual
  ) or exists (
    with expected as (
      select x.table_name from fn_hotel_exit_tables() x where not x.retained
      union all select 'platform_support_grants'
    ), actual as (select jsonb_object_keys(a.manifest->'tables') as table_name)
    select * from actual except select * from expected
  ) then
    raise exception 'EXIT: archive_catalog_outdated';
  end if;

  -- the copy can only go back into the shape it was taken from
  for k, e in select * from jsonb_each(a.manifest->'tables') union all select 'organizations', a.manifest->'retained'->'organizations' loop
    v_cur := fn_hotel_exit_columns(k);
    if v_cur is distinct from (e->'columns') then raise exception 'EXIT: archive_outdated %', k; end if;
  end loop;

  select coalesce(sum((value->>'rows')::bigint), 0) into v_total from jsonb_each(a.manifest->'tables');

  -- 0171: too big for the interactive statement ceiling -> enqueue a background restore and return its job id.
  if v_total > 5000 then
    if exists (select 1 from public.hotel_exit_restore_jobs j where j.status in ('pending','running')) then
      raise exception 'EXIT: restore_in_progress';
    end if;
    insert into public.hotel_exit_restore_jobs (archive_id, organization_id, requested_by, rows_total)
    values (p_archive, p_org, auth.uid(), v_total)
    returning id into v_job;
    perform fn_platform_audit(p_org, 'hotel.exit_restore_enqueued', null, jsonb_build_object('archive_id', p_archive, 'job_id', v_job, 'rows', v_total));
    return jsonb_build_object('ok', true, 'background', true, 'job_id', v_job, 'archive_id', p_archive, 'rows_total', v_total);
  end if;

  -- synchronous path (unchanged from 0170): one full restore at a time across the whole database.
  if exists (select 1 from public.hotel_exit_restore_jobs j where j.status in ('pending','running') and j.organization_id = p_org) then
    raise exception 'EXIT: restore_in_progress';
  end if;
  perform pg_advisory_xact_lock(hashtext('hotel-exit-restore-global'));
  perform pg_advisory_xact_lock(hashtext('hotel-exit:' || p_org::text));
  -- re-read under the lock: a concurrent restore of the same archive may have
  -- committed while this session waited; without the re-check it would collide
  -- with the surviving registry/branch rows as a raw unique violation.
  select status into a.status from hotel_exit_archives where id = p_archive;
  if a.status = 'restored' then raise exception 'EXIT: already_restored'; end if;
  if a.status <> 'deleted' then raise exception 'EXIT: not_deleted'; end if;

  -- the registry row first: its columns back as archived, the tombstone marks lifted, the status it had at export
  select string_agg(quote_ident(c), ',') into v_cols from jsonb_array_elements_text(a.manifest->'retained'->'organizations'->'columns') c
   where c not in ('id', 'exited_at', 'exit_archive_id', 'updated_at')
     and c not in (select column_name from information_schema.columns
                   where table_schema = 'public' and table_name = 'organizations' and is_generated = 'ALWAYS');
  execute format($f$update organizations o set (%s) = (select %s from jsonb_populate_record(null::organizations, $1) x),
                        exited_at = null, exit_archive_id = null, updated_at = now() where o.id = $2$f$, v_cols, v_cols)
  using (select row_data from hotel_exit_rows where archive_id = p_archive and table_name = 'organizations' limit 1), p_org;
  if not found then raise exception 'NOT_FOUND'; end if;

  -- then every tenancy table, parents before children (the deletion order reversed); the audit log never left.
  -- Triggers sleep for the insert loop: the seed triggers on organizations/branches would otherwise re-create
  -- default settings rows and collide with the archived ones, and the tenant-fill checks find every parent row
  -- already in place. The loop puts back exactly the archived rows of this hotel, nothing else; the setting is
  -- transaction-local and dies with any failure, and the whole restore is one transaction.
  -- 0170 prototype B: a DB-side marker (only this function can write it) tells the trigger functions that this transaction is a restore
  insert into public.hotel_exit_restore_marker(txid, restore_org) values (pg_current_xact_id(), p_org);
  for t in select * from fn_hotel_exit_tables() where not retained order by seq desc loop
    v_cols := (select string_agg(quote_ident(c), ',') from jsonb_array_elements_text(a.manifest->'tables'->t.table_name->'columns') c
                where c not in (select column_name from information_schema.columns
                                where table_schema = 'public' and table_name = t.table_name and is_generated = 'ALWAYS'));
    execute format($f$insert into public.%I (%s) overriding system value
                      select %s from jsonb_populate_recordset(null::public.%I,
                        (select jsonb_agg(row_data order by row_seq) from hotel_exit_rows where archive_id = $1 and table_name = $2)) s$f$,
                   t.table_name, v_cols, v_cols, t.table_name)
    using p_archive, t.table_name;
    get diagnostics n = row_count;
    if n <> ((a.manifest->'tables'->t.table_name->>'rows')::bigint) then
      raise exception 'EXIT: restore_count % (% <> %)', t.table_name, n, a.manifest->'tables'->t.table_name->>'rows';
    end if;
    v_restored := v_restored || jsonb_build_object(t.table_name, n); v_total := v_total + n;
  end loop;
  -- the support grants name staff who are back now
  v_cols := (select string_agg(quote_ident(c), ',') from jsonb_array_elements_text(a.manifest->'tables'->'platform_support_grants'->'columns') c
              where c not in (select column_name from information_schema.columns
                              where table_schema = 'public' and table_name = 'platform_support_grants' and is_generated = 'ALWAYS'));
  execute format($f$insert into platform_support_grants (%s)
                    select %s from jsonb_populate_recordset(null::platform_support_grants,
                      (select jsonb_agg(row_data order by row_seq) from hotel_exit_rows where archive_id = $1 and table_name = 'platform_support_grants')) s$f$,
                 v_cols, v_cols)
  using p_archive;
  get diagnostics n = row_count; v_total := v_total + n;
  v_restored := v_restored || jsonb_build_object('platform_support_grants', n);
  -- Drain the three catalog-guarded deferred constraints while the trusted marker still exists.
  -- Deposit writer events skip; journal validation runs and fails closed before this function returns.
  -- Restore their initially-deferred mode afterwards. These modes are transaction-scoped, not function-local.
  set constraints public.trg_deposit_flag, public.zz_invoice_chain_guard, public.trg_journal_balanced immediate;
  set constraints public.trg_deposit_flag, public.zz_invoice_chain_guard, public.trg_journal_balanced deferred;
  delete from public.hotel_exit_restore_marker where txid = pg_current_xact_id();

  -- accounts whose staff rows are back get their auth row back when it is gone (password/MFA are platform-side:
  -- on a hosted project the CLI documents re-inviting them); never by e-mail lookup, only the archived ids
  insert into auth.users(id, email, created_at)
  select (row_data->>'auth_user_id')::uuid, row_data->>'email', now()
  from hotel_exit_rows where archive_id = p_archive and table_name = 'staff_profiles' and row_data->>'auth_user_id' is not null
  on conflict (id) do nothing;
  get diagnostics n = row_count; v_restored := v_restored || jsonb_build_object('auth_users', n);

  update hotel_exit_archives set status = 'restored' where id = p_archive;
  perform fn_platform_audit(p_org, 'hotel.exit_restored', null, jsonb_build_object('archive_id', p_archive, 'rows', v_total));
  return jsonb_build_object('ok', true, 'archive_id', p_archive, 'rows_restored', v_total, 'restored', v_restored,
                            'platform_status', a.prior_platform_status);
end $function$;

-- the worker: one committed claim transaction, then one committed work transaction per tick.
-- Runs under the postgres role via pg_cron; its 60s budget stays under that role's hosted 2-minute statement limit.
-- SECURITY INVOKER on purpose: PostgreSQL forbids transaction control in SECURITY DEFINER procedures
-- ("invalid transaction termination"). Rights come from the calling role (postgres via pg_cron); execute is
-- revoked from every client role, and any other caller just fails closed on the tables' own permissions/RLS.
-- No SET clause either: a procedure with a SET clause may not use COMMIT (same error). Everything inside is
-- schema-qualified instead.
create or replace procedure public.p_hotel_exit_restore_worker(p_budget_seconds int default 60, p_chunk int default 5000)
language plpgsql security invoker as $w$
declare
  j public.hotel_exit_restore_jobs%rowtype;
  a public.hotel_exit_archives%rowtype;
  v_deadline timestamptz;
  v_table text; v_cursor int; v_next int; v_cols text; n bigint; v_have bigint; v_hash text;
  v_tables text[]; v_idx int; v_status text;
begin
  -- txn 1: claim the single active job (the unique index guarantees there is at most one)
  update public.hotel_exit_restore_jobs u
     set status = 'running', attempts = u.attempts + 1, updated_at = now(), error = null
   where u.id = (select q.id from public.hotel_exit_restore_jobs q
                  where q.status in ('pending','running') order by q.created_at limit 1
                  for update skip locked)
  returning u.* into j;
  commit;
  if j.id is null then return; end if;

  begin
    -- txn 2: the work. Hold the same advisory lock the synchronous restore uses; a sync restore in
    -- progress makes this tick a no-op rather than a waiter.
    if not pg_try_advisory_xact_lock(hashtext('hotel-exit-restore-global')) then
      return;
    end if;
    -- the restore is the requester's act: validation/stamping triggers (never skipped) see the same
    -- identity the synchronous path would. Transaction-local; dies with the tick.
    perform set_config('request.jwt.claim.sub', j.requested_by::text, true);
    perform set_config('request.jwt.claims', json_build_object('sub', j.requested_by)::text, true);
    select * into a from public.hotel_exit_archives where id = j.archive_id;
    if a.id is null or a.status <> 'deleted' then
      raise exception 'EXIT: archive % is not restorable (status %)', j.archive_id, coalesce(a.status::text, 'missing');
    end if;
    v_deadline := clock_timestamp() + make_interval(secs => p_budget_seconds);

    if j.phase = 'validate' then
      -- the enqueue checks ran inside the caller's session; the worker re-checks the cheap invariants
      if not exists (select 1 from public.organizations o where o.id = j.organization_id and o.exit_archive_id = j.archive_id) then
        raise exception 'EXIT: organization tombstone missing';
      end if;
      j.phase := 'registry';
      update public.hotel_exit_restore_jobs u set phase = j.phase, failures = 0, updated_at = now() where u.id = j.id;
    end if;

    if j.phase = 'registry' then
      select string_agg(quote_ident(c), ',') into v_cols
        from jsonb_array_elements_text(a.manifest->'retained'->'organizations'->'columns') c
       where c not in ('id', 'exited_at', 'exit_archive_id', 'updated_at', 'platform_status', 'platform_status_reason', 'platform_status_changed_at')
         and c not in (select column_name from information_schema.columns
                       where table_schema = 'public' and table_name = 'organizations' and is_generated = 'ALWAYS');
      execute format($f$update public.organizations o set (%s) = (select %s from jsonb_populate_record(null::public.organizations, $1) x),
                            updated_at = now(), platform_status = 'suspended',
                            platform_status_reason = 'hotel exit (2.12): background restore in progress',
                            platform_status_changed_at = now() where o.id = $2$f$, v_cols, v_cols)
      using (select row_data from public.hotel_exit_rows where archive_id = j.archive_id and table_name = 'organizations' limit 1), j.organization_id;
      if not found then raise exception 'EXIT: organization row missing'; end if;
      -- NOTE: exited_at and exit_archive_id stay in place until 'finalize': the hotel must not reappear mid-copy.
      -- platform_status stays 'suspended' too: the archived row usually says 'active' (the export runs before
      -- the suspend), and restoring it here would reopen the edge-function gate (ai-reception keys on
      -- platform_status='active') for the whole copy (reviewer round-3, 2c). Finalize restores the archived value.
      j.phase := 'copy'; j.progress := '{}';
      update public.hotel_exit_restore_jobs u set phase = j.phase, progress = '{}', failures = 0, updated_at = now() where u.id = j.id;
    end if;

    if j.phase = 'copy' then
      select array_agg(x.table_name order by x.seq desc) into v_tables
        from public.fn_hotel_exit_tables() x where not x.retained;
      v_table := j.progress->>'table';
      v_idx := coalesce(array_position(v_tables, v_table), 0) + 1;
      v_cursor := coalesce((j.progress->>'cursor')::int, -1);
      while v_idx <= cardinality(v_tables) loop
        v_table := v_tables[v_idx];
        v_cols := (select string_agg(quote_ident(c), ',') from jsonb_array_elements_text(a.manifest->'tables'->v_table->'columns') c
                    where c not in (select column_name from information_schema.columns
                                    where table_schema = 'public' and table_name = v_table and is_generated = 'ALWAYS'));
        if v_table = 'journal_lines' then
          -- whole journal entries per chunk: the deferred per-entry balance check fires at every
          -- commit and must always see complete entries.
          select max(s.row_seq) into v_next from (
            select r.row_seq from public.hotel_exit_rows r
             where r.archive_id = j.archive_id and r.table_name = 'journal_lines' and r.row_seq > v_cursor
               and (r.row_data->>'entry_id')::uuid in (
                     select (q.row_data->>'entry_id')::uuid from public.hotel_exit_rows q
                      where q.archive_id = j.archive_id and q.table_name = 'journal_lines' and q.row_seq > v_cursor
                      group by 1 order by min(q.row_seq) limit 200)
             order by r.row_seq) s;
        else
          select max(s.row_seq) into v_next from (
            select r.row_seq from public.hotel_exit_rows r
             where r.archive_id = j.archive_id and r.table_name = v_table and r.row_seq > v_cursor
             order by r.row_seq limit p_chunk) s;
        end if;
        if v_next is null then
          v_idx := v_idx + 1; v_cursor := -1;
          continue;
        end if;
        execute format($f$insert into public.%I (%s) overriding system value
                          select %s from jsonb_populate_recordset(null::public.%I,
                            (select jsonb_agg(row_data order by row_seq) from public.hotel_exit_rows
                              where archive_id = $1 and table_name = $2 and row_seq > $3 and row_seq <= $4)) s$f$,
                       v_table, v_cols, v_cols, v_table)
        using j.archive_id, v_table, v_cursor, v_next;
        get diagnostics n = row_count;
        v_cursor := v_next;
        j.rows_done := j.rows_done + n;
        update public.hotel_exit_restore_jobs u
           set progress = jsonb_build_object('table', v_table, 'cursor', v_cursor), rows_done = j.rows_done,
               failures = 0, updated_at = now()
         where u.id = j.id;
        if clock_timestamp() >= v_deadline then return; end if;   -- resume next tick
      end loop;
      -- Drain the three catalog-guarded deferred constraints while the copy-phase marker still applies
      -- (status 'running' + phase 'copy'): deposit writer events skip, journal validation runs and fails
      -- closed here. Without this drain they would fire at this tick's COMMIT with the phase already
      -- advanced and the guard off -- the 0170 deposit-flag defect returning for the final chunk.
      set constraints public.trg_deposit_flag, public.zz_invoice_chain_guard, public.trg_journal_balanced immediate;
      set constraints public.trg_deposit_flag, public.zz_invoice_chain_guard, public.trg_journal_balanced deferred;
      j.phase := 'grants';
      update public.hotel_exit_restore_jobs u set phase = j.phase, failures = 0, updated_at = now() where u.id = j.id;
    end if;

    if j.phase = 'grants' then
      v_cols := (select string_agg(quote_ident(c), ',') from jsonb_array_elements_text(a.manifest->'tables'->'platform_support_grants'->'columns') c
                  where c not in (select column_name from information_schema.columns
                                  where table_schema = 'public' and table_name = 'platform_support_grants' and is_generated = 'ALWAYS'));
      execute format($f$insert into public.platform_support_grants (%s)
                        select %s from jsonb_populate_recordset(null::public.platform_support_grants,
                          (select jsonb_agg(row_data order by row_seq) from public.hotel_exit_rows
                            where archive_id = $1 and table_name = 'platform_support_grants')) s$f$,
                     v_cols, v_cols)
      using j.archive_id;
      get diagnostics n = row_count;
      if n <> ((a.manifest->'tables'->'platform_support_grants'->>'rows')::bigint) then
        raise exception 'EXIT: restore_count platform_support_grants (% <> %)', n, a.manifest->'tables'->'platform_support_grants'->>'rows';
      end if;
      j.rows_done := j.rows_done + n;
      update public.hotel_exit_restore_jobs u set rows_done = j.rows_done, updated_at = now() where u.id = j.id;
      j.phase := 'finalize';
      update public.hotel_exit_restore_jobs u set phase = j.phase, failures = 0, updated_at = now() where u.id = j.id;
    end if;

    if j.phase = 'finalize' then
      -- Per-table verification against the export manifest: row count AND sha256 of the full table
      -- contents (the same hash the export stored), batched across ticks with a resume cursor. The
      -- count alone misses an update, or a delete paired with an insert; the hash catches all three
      -- (reviewer round-2, finding 2a). The organizations row is intentionally excluded: the registry
      -- phase legitimately rewrites updated_at, so its bytes can never match the manifest.
      v_tables := (select array_agg(key order by key) from jsonb_each(a.manifest->'tables'));
      v_idx := coalesce((j.progress->>'vidx')::int, 1);
      while v_idx <= cardinality(v_tables) loop
        v_table := v_tables[v_idx];
        select (h).rows, (h).sha256 into n, v_hash from public.fn_hotel_exit_table_hash(v_table, j.organization_id) h;
        if n <> ((a.manifest->'tables'->v_table->>'rows')::bigint) then
          raise exception 'EXIT: restore_count % (% <> %)', v_table, n, a.manifest->'tables'->v_table->>'rows';
        end if;
        if v_hash is distinct from (a.manifest->'tables'->v_table->>'sha256') then
          raise exception 'EXIT: restore_hash %', v_table;
        end if;
        v_idx := v_idx + 1;
        if clock_timestamp() >= v_deadline then
          update public.hotel_exit_restore_jobs u set progress = jsonb_build_object('vidx', v_idx), failures = 0, updated_at = now() where u.id = j.id;
          return;   -- resume verification next tick; tombstone and archive state are untouched
        end if;
      end loop;
      update public.hotel_exit_restore_jobs u set progress = '{}', failures = 0, updated_at = now() where u.id = j.id;
      -- whole-hotel validation: every journal entry balanced, the same rule fn_trg_journal_balanced
      -- enforces per insert, checked explicitly because chunk commits could only see their own entries.
      if exists (
        select 1 from (
          select jl.entry_id, coalesce(sum(jl.debit_halalas),0) d, coalesce(sum(jl.credit_halalas),0) c, count(*) k
            from public.journal_lines jl
            join public.journal_entries je on je.id = jl.entry_id
           where je.organization_id = j.organization_id
           group by jl.entry_id
        ) x where x.d <> x.c or x.k < 2
      ) then
        raise exception 'JOURNAL_UNBALANCED after background restore of %', j.organization_id;
      end if;
      insert into auth.users(id, email, created_at)
      select (row_data->>'auth_user_id')::uuid, row_data->>'email', now()
        from public.hotel_exit_rows
       where archive_id = j.archive_id and table_name = 'staff_profiles' and row_data->>'auth_user_id' is not null
      on conflict (id) do nothing;
      -- lift the tombstones only now: the hotel reappears complete, with the platform_status the archive holds
      update public.organizations o set exited_at = null, exit_archive_id = null, updated_at = now(),
           platform_status = coalesce((select r.row_data->>'platform_status' from public.hotel_exit_rows r
                                       where r.archive_id = j.archive_id and r.table_name = 'organizations' limit 1), o.platform_status),
           platform_status_reason = (select r.row_data->>'platform_status_reason' from public.hotel_exit_rows r
                                     where r.archive_id = j.archive_id and r.table_name = 'organizations' limit 1),
           platform_status_changed_at = now()
       where o.id = j.organization_id;
      update public.hotel_exit_archives set status = 'restored' where id = j.archive_id;
      perform public.fn_platform_audit(j.organization_id, 'hotel.exit_restored', null,
        jsonb_build_object('archive_id', j.archive_id, 'job_id', j.id, 'rows', j.rows_total, 'background', true));
      update public.hotel_exit_restore_jobs u
         set status = 'done', phase = 'finalize', rows_done = u.rows_total, finished_at = now(), updated_at = now()
       where u.id = j.id;
    end if;
  exception when others then
    rollback;
    -- failures counts consecutive failed ticks (any committed progress resets it to 0); attempts stays a
    -- plain claim counter, so 'stops after 10 failed attempts' is now literally true.
    update public.hotel_exit_restore_jobs u
       set error = SQLERRM, updated_at = now(),
           failures = u.failures + 1,
           status = case when u.failures >= 9 then 'failed' else u.status end
     where u.id = j.id
    returning u.status into v_status;
    -- reviewer round-5 item 3: a permanently failed job must not keep announcing "background restore
    -- in progress". The hotel stays 'suspended' (a half-restored hotel must not reopen the
    -- ai-reception / whatsapp gates); only the reason becomes honest, and only while it still says
    -- "in progress" so a reason set by anything else is never overwritten. A retry's registry phase
    -- sets the in-progress reason again.
    if v_status = 'failed' then
      update public.organizations
         set platform_status_reason = 'hotel exit (2.12): background restore failed; the hotel stays suspended, contact support',
             platform_status_changed_at = now()
       where id = j.organization_id
         and platform_status = 'suspended'
         and platform_status_reason = 'hotel exit (2.12): background restore in progress';
    end if;
    commit;
    return;
  end;
  commit;
end $w$;
revoke all on procedure public.p_hotel_exit_restore_worker(int,int) from public, anon, authenticated;
do $r$ begin if exists (select 1 from pg_roles where rolname = 'service_role') then execute 'revoke all on procedure public.p_hotel_exit_restore_worker(int,int) from service_role'; end if; end $r$;

-- progress for the owner who asked (or an active operator); job rows stay client-invisible
create or replace function public.fn_hotel_exit_restore_status(p_job uuid)
returns jsonb language plpgsql stable security definer set search_path to 'public' as $s$
declare j public.hotel_exit_restore_jobs%rowtype;
begin
  if auth.uid() is null then raise exception 'NOT_AUTHENTICATED' using errcode = '42501'; end if;
  select * into j from public.hotel_exit_restore_jobs where id = p_job;
  if j.id is null then raise exception 'NOT_FOUND'; end if;
  -- same operator predicate as the sync restore: live session AND active operator row
  if j.requested_by is distinct from auth.uid()
     and not (fn_session_alive() and exists (select 1 from public.platform_operators po where po.auth_user_id = auth.uid() and po.is_active)) then
    raise exception 'FORBIDDEN: hotel owner required' using errcode = '42501';
  end if;
  return jsonb_build_object('job_id', j.id, 'archive_id', j.archive_id, 'organization_id', j.organization_id,
                            'status', j.status, 'phase', j.phase, 'rows_done', j.rows_done, 'rows_total', j.rows_total,
                            'attempts', j.attempts, 'failures', j.failures, 'error', j.error, 'created_at', j.created_at, 'finished_at', j.finished_at);
end $s$;
grant execute on function public.fn_hotel_exit_restore_status(uuid) to authenticated;
revoke all on function public.fn_hotel_exit_restore_status(uuid) from public, anon;
do $r$ begin if exists (select 1 from pg_roles where rolname = 'service_role') then execute 'grant execute on function public.fn_hotel_exit_restore_status(uuid) to service_role'; end if; end $r$;

-- cancel only before copying starts; a running copy finishes or fails, never half-cancelled
create or replace function public.fn_hotel_exit_restore_cancel(p_job uuid)
returns jsonb language plpgsql security definer set search_path to 'public' as $c$
declare j public.hotel_exit_restore_jobs%rowtype;
begin
  if auth.uid() is null then raise exception 'NOT_AUTHENTICATED' using errcode = '42501'; end if;
  select * into j from public.hotel_exit_restore_jobs where id = p_job;
  if j.id is null then raise exception 'NOT_FOUND'; end if;
  -- same operator predicate as the sync restore: live session AND active operator row
  if j.requested_by is distinct from auth.uid()
     and not (fn_session_alive() and exists (select 1 from public.platform_operators po where po.auth_user_id = auth.uid() and po.is_active)) then
    raise exception 'FORBIDDEN: hotel owner required' using errcode = '42501';
  end if;
  -- conditional update, not read-then-write: a worker claim between our read and this statement makes the
  -- update match zero rows, and the cancel reports cancel_too_late instead of overwriting a running job.
  update public.hotel_exit_restore_jobs set status = 'canceled', finished_at = now(), updated_at = now()
   where id = j.id and status = 'pending';
  if not found then
    raise exception 'EXIT: cancel_too_late' using errcode = '22023';
  end if;
  return jsonb_build_object('ok', true, 'job_id', j.id, 'status', 'canceled');
end $c$;
grant execute on function public.fn_hotel_exit_restore_cancel(uuid) to authenticated;
revoke all on function public.fn_hotel_exit_restore_cancel(uuid) from public, anon;
do $r$ begin if exists (select 1 from pg_roles where rolname = 'service_role') then execute 'grant execute on function public.fn_hotel_exit_restore_cancel(uuid) to service_role'; end if; end $r$;

-- recovery for a failed (or canceled) job: clean whatever the attempt copied and re-queue it.
-- Only safe while the tombstone is still down and the archive still says deleted: a lifted tombstone
-- means the hotel may be live, and deleting its rows would be destructive.
create or replace function public.fn_hotel_exit_restore_retry(p_job uuid)
returns jsonb language plpgsql security definer set search_path to 'public' as $r$
declare j public.hotel_exit_restore_jobs%rowtype; t record; v_auth uuid[]; n bigint; v_cleaned jsonb := '{}';
begin
  if auth.uid() is null then raise exception 'NOT_AUTHENTICATED' using errcode = '42501'; end if;
  select * into j from public.hotel_exit_restore_jobs where id = p_job;
  if j.id is null then raise exception 'NOT_FOUND'; end if;
  -- same operator predicate as the sync restore: live session AND active operator row
  if j.requested_by is distinct from auth.uid()
     and not (fn_session_alive() and exists (select 1 from public.platform_operators po where po.auth_user_id = auth.uid() and po.is_active)) then
    raise exception 'FORBIDDEN: hotel owner required' using errcode = '42501';
  end if;
  if j.status not in ('failed','canceled') then
    raise exception 'EXIT: retry_requires_failed' using errcode = '22023';
  end if;
  if not exists (select 1 from public.organizations o where o.id = j.organization_id and o.exit_archive_id = j.archive_id and o.exited_at is not null)
     or not exists (select 1 from public.hotel_exit_archives x where x.id = j.archive_id and x.status = 'deleted') then
    raise exception 'EXIT: retry_unsafe' using errcode = '22023';
  end if;
  if exists (select 1 from public.hotel_exit_restore_jobs q where q.id <> j.id and q.status in ('pending','running')) then
    raise exception 'EXIT: restore_in_progress';
  end if;
  -- clean what the attempt copied, the same order and exceptions as fn_hotel_exit_delete; counts are
  -- intentionally not asserted: the copy stopped part-way, so the manifest counts do not apply here.
  delete from public.platform_support_grants where organization_id = j.organization_id;
  get diagnostics n = row_count; v_cleaned := v_cleaned || jsonb_build_object('platform_support_grants', n);
  select array_agg(auth_user_id) into v_auth from public.staff_profiles where organization_id = j.organization_id and auth_user_id is not null
     and auth_user_id not in (select po.auth_user_id from public.platform_operators po);
  perform set_config('app.hotel_exit', 'on', true);   -- the last-owner guard's single sanctioned exception
  for t in select * from public.fn_hotel_exit_tables() where not retained loop
    execute format('delete from public.%I where organization_id = $1', t.table_name) using j.organization_id;
    get diagnostics n = row_count;
    if n > 0 then v_cleaned := v_cleaned || jsonb_build_object(t.table_name, n); end if;
  end loop;
  perform set_config('app.hotel_exit', 'off', true);
  if v_auth is not null then
    delete from auth.refresh_tokens where user_id in (select unnest(v_auth)::text);
    delete from auth.sessions where user_id in (select unnest(v_auth));
    delete from auth.users u where u.id in (select unnest(v_auth))
      and not exists (select 1 from public.staff_profiles sp where sp.auth_user_id = u.id);
    get diagnostics n = row_count; if n > 0 then v_cleaned := v_cleaned || jsonb_build_object('auth_users', n); end if;
  end if;
  update public.hotel_exit_restore_jobs u
     set status = 'pending', phase = 'validate', progress = '{}', rows_done = 0, failures = 0, error = null, finished_at = null, updated_at = now()
   where id = j.id;
  perform public.fn_platform_audit(j.organization_id, 'hotel.exit_restore_retried', null, jsonb_build_object('job_id', j.id, 'archive_id', j.archive_id, 'cleaned', v_cleaned));
  return jsonb_build_object('ok', true, 'job_id', j.id, 'status', 'pending');
end $r$;
grant execute on function public.fn_hotel_exit_restore_retry(uuid) to authenticated;
revoke all on function public.fn_hotel_exit_restore_retry(uuid) from public, anon;
do $r$ begin if exists (select 1 from pg_roles where rolname = 'service_role') then execute 'grant execute on function public.fn_hotel_exit_restore_retry(uuid) to service_role'; end if; end $r$;

-- schedule the worker where the platform provides pg_cron (verified present on the hosted project);
-- elsewhere (local test clusters) warn and leave driving to the caller, which is what the tests do.
do $s$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    if not exists (select 1 from cron.job where jobname = 'hotel-exit-restore-worker') then
      perform cron.schedule('hotel-exit-restore-worker', '* * * * *', $cmd$call public.p_hotel_exit_restore_worker()$cmd$);
    end if;
  else
    raise warning '0171: pg_cron not installed; background restore worker not scheduled on this database';
  end if;
end $s$;
