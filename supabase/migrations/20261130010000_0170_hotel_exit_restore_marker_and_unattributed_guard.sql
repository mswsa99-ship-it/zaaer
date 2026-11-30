-- 0170 hotel exit: restore without superuser, and a refusal for unattributed rows (new implementation, minimal, additive).
-- A. The restore no longer relies on session_replication_role (a hosted non-superuser owner cannot set it). A private marker
--    (xid8 + hotel + purpose, no client grants) written only by fn_hotel_exit_restore tells the 20 writer-reaching trigger
--    functions to return early for rows of the restored hotel in that transaction. Validation and stamping triggers are NOT skipped.
-- B. fn_hotel_exit_delete refuses, after the owner, confirmation and export checks and before any change, when rows with a NULL
--    organization_id still point at the hotel through branch_id, reservation_id or conversation_id (the branch cascade would
--    delete them without archiving them). It deletes nothing and changes no policy.
-- C. Re-restoring an already-restored archive now raises 'EXIT: already_restored' instead of the generic
--    'EXIT: not_deleted' (checked before and after the restore locks). API TEXT CHANGE: 'EXIT: not_deleted' is no
--    longer returned for an already-restored archive; no client or RPC caller in the repo depends on the old text
--    (grep outside migrations/tests: zero hits).
-- D. All full restores serialize on a cluster-wide advisory lock (one restore at a time): a 316k-row restore needs
--    ~0.85 GB of backend memory and runs for minutes, and concurrent restores on a small server can OOM-crash the
--    database for every hotel. A waiter holds its connection until the running restore commits or rolls back (or
--    its own statement_timeout fires); a hung restore blocks all restores until it ends.
--    A function cannot extend its calling statement's statement_timeout from inside (proven in scratch),
--    so a restore longer than the caller role's budget is cancelled with 57014 and rolls back atomically.
-- Both patches are once-only text replaces pinned by md5 of the definition they expect. Local synthetic tests only so far;
-- nothing is applied to any hosted project by this file being present.

do $g$ begin
  if md5(pg_get_functiondef('public.fn_hotel_exit_restore(uuid,uuid,text)'::regprocedure)) <> '494989f71a80606b2edaf0929a70f8af' then
    raise exception '0170: fn_hotel_exit_restore is not the expected post-0167 definition';
  end if;
end $g$;

create table if not exists public.hotel_exit_restore_marker (
  txid xid8 not null,
  restore_org uuid not null,
  purpose text not null default 'hotel_exit_restore' check (purpose = 'hotel_exit_restore'),
  primary key (txid, restore_org)
);
alter table public.hotel_exit_restore_marker enable row level security;
revoke all on public.hotel_exit_restore_marker from public, anon, authenticated;
do $r$ begin if exists (select 1 from pg_roles where rolname = 'service_role') then execute 'revoke all on public.hotel_exit_restore_marker from service_role'; end if; end $r$;

-- true only inside a restore transaction for that hotel; the row can be written only by the restore function owner
create or replace function public.fn_hotel_exit_restoring(p_org text default null)
returns boolean language sql stable security definer set search_path to 'public' as $f$
  select exists (select 1 from public.hotel_exit_restore_marker m
                  where m.txid = pg_current_xact_id() and (p_org is not null and m.restore_org::text = p_org));
$f$;
revoke all on function public.fn_hotel_exit_restoring(text) from public, anon, authenticated, service_role;

-- the 20 trigger functions whose call graph reaches a writer (GL posting, review items, audit, alerts, staff messages, seeds) return early inside a restore (replica mode used to suppress them). Validation and stamping triggers are NOT skipped.
-- Guarded text patch pinned to the exact current definition; fail closed on any other shape.
do $p$ declare r record; d text; p text; n int := 0; begin
  for r in select * from (values
('fn_branch_bootstrap_accounts','47e3d411ab62df1843859c320bc217f2'),
    ('fn_trg_bank_release_target','75a714ace0ae4f94c84529475c3f23bf'),
    ('fn_trg_branch_journey_settings','84e39c224b2d811ecf50308ce6693967'),
    ('fn_trg_deposit_flag','083b7c9d912e2ca0ed7de86e7ce44bdd'),
    ('fn_trg_discount_flag','32984279e835152e3ac1de1963a08d99'),
    ('fn_trg_expense_anomaly','d59730669ebd3bef11792f7d8353f89a'),
    ('fn_trg_finance_refund_gate','3fd03b74df1caa794b0204b82b376213'),
    ('fn_trg_gl_expense','41674732878c6526c8f85a0859365f78'),
    ('fn_trg_gl_payout','775d050f9b1e20017f8c7a5acb4e5237'),
    ('fn_trg_gl_voucher','991e48e7113530741a89cce3d869e9b6'),
    ('fn_trg_invoice_sync_closed','58b11cc748da19226c81968e3bcd19f3'),
    ('fn_trg_journey_deposit_refund','d44de65c313415f5a26e96d1bed7400a'),
    ('fn_trg_journey_handoff','6423e5b9af37202f08b8b182b06133ee'),
    ('fn_trg_journey_product_order','ab01b9aa76ef6f3f60f8c6bf6e11da44'),
    ('fn_trg_payout_difference_review','ba1979192e479fe97b8a750e63987b58'),
    ('fn_trg_pos_difference_review','0c20a0d8a8db78a6a3f5b03a6cfd2a12'),
    ('fn_trg_sync_closed','14fbed178b67e407a11bd1c21d3cb3f2'),
    ('fn_trg_voucher_anomaly','1d5d4d6ec80c494e0fbc4692b5e66546'),
    ('fn_trg_whatsapp_contact_burst','1e892519516ab11812886d6ef07d27f2'),
    ('fn_trg_zero_price_flag','66a3e99b4717b4474684c4dd522a68b6')
  ) v(fname, pin) loop
    select pg_get_functiondef(p.oid) into d from pg_proc p where p.proname = r.fname and p.pronamespace = 'public'::regnamespace and p.pronargs = 0;
    if d is null or md5(d) <> r.pin then raise exception '0170: trigger function % has an unexpected definition', r.fname; end if;
    if (length(d) - length(replace(d, E'\nbegin\n', ''))) <> length(E'\nbegin\n') then raise exception '0170: trigger function % has an unexpected body shape', r.fname; end if;
    p := replace(d, E'\nbegin\n', E'\nbegin\n  if public.fn_hotel_exit_restoring(coalesce(case when tg_op = ''DELETE'' then to_jsonb(old)->>''organization_id'' else to_jsonb(new)->>''organization_id'' end, (select bb.organization_id::text from public.branches bb where bb.id = nullif(case when tg_op = ''DELETE'' then to_jsonb(old)->>''branch_id'' else to_jsonb(new)->>''branch_id'' end, '''')::uuid))) then return case when tg_op = ''DELETE'' then old else new end; end if;\n');
    execute p; n := n + 1;
  end loop;
  if n <> 20 then raise exception '0170: patched % trigger functions, expected 20', n; end if;
end $p$;

-- Pin the named deferred set, including internal RI triggers on every restorable table.
do $d$ begin
  if (select coalesce(array_agg(distinct c.relname::text || '.' || t.tgname::text order by c.relname::text || '.' || t.tgname::text), '{}'::text[])
      from pg_trigger t join pg_class c on c.oid=t.tgrelid
      where c.relnamespace='public'::regnamespace and t.tgdeferrable
        and c.relname in (select table_name from fn_hotel_exit_tables() where not retained))
     is distinct from array['financial_vouchers.trg_deposit_flag','invoices.zz_invoice_chain_guard','journal_lines.trg_journal_balanced']::text[] then
    raise exception '0170: unexpected deferred constraint set on restorable tables';
  end if;
end $d$;

CREATE OR REPLACE FUNCTION public.fn_hotel_exit_restore(p_org uuid, p_archive uuid, p_confirm_id text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare a hotel_exit_archives%rowtype; t record; k text; e jsonb; v_cols text; n bigint; v_total bigint := 0;
        v_restored jsonb := '{}'; v_cur jsonb;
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
  -- one full restore at a time across the whole database: a big restore needs
  -- ~0.85 GB of backend memory and takes minutes; concurrent restores on a
  -- small server can OOM-crash the backend and restart the database for every
  -- hotel. A waiter holds its connection until the running restore commits or
  -- rolls back (or its own statement_timeout fires).
  perform pg_advisory_xact_lock(hashtext('hotel-exit-restore-global'));
  perform pg_advisory_xact_lock(hashtext('hotel-exit:' || p_org::text));
  -- re-read under the lock: a concurrent restore of the same archive may have
  -- committed while this session waited; without the re-check it would collide
  -- with the surviving registry/branch rows as a raw unique violation.
  select status into a.status from hotel_exit_archives where id = p_archive;
  if a.status = 'restored' then raise exception 'EXIT: already_restored'; end if;
  if a.status <> 'deleted' then raise exception 'EXIT: not_deleted'; end if;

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

-- B. unattributed-rows guard
-- 0170G (local prototype, new implementation, NOT registered): hotel-exit delete fails closed on rows that
-- belong to the hotel by branch but carry no organization_id (they are not archived and a branch cascade would delete them).
-- Non-destructive: raises after the authority, suspension, confirmation and export checks and before any delete or state change. Guarded once-only text patch pinned by md5.
do $g$ declare r oid; d text; nd text; anchor constant text := E'  -- support grants name a staff member of the hotel: they leave first'; blk text;
begin
  select p.oid, pg_get_functiondef(p.oid) into r, d from pg_proc p where p.pronamespace='public'::regnamespace and p.proname='fn_hotel_exit_delete';
  if r is null then raise exception '0170G: fn_hotel_exit_delete missing'; end if;
  if md5((select prosrc from pg_proc where oid=r)) <> 'cb774addc8bf3caeeba4b470deba7f05' then raise exception '0170G: fn_hotel_exit_delete is not the reviewed definition'; end if;
  if position(anchor in d) = 0 then raise exception '0170G: anchor missing'; end if;
  blk := E'  -- 0170G: rows of this hotel that no organization_id names are neither archived nor counted; refuse before anything is deleted\n'
      || E'  declare v_rel record; begin\n'
      || E'  for t in select c.relname::text as table_name, c.oid as reloid from fn_hotel_exit_tables() ft join pg_class c on c.relnamespace = ''public''::regnamespace and c.relname = ft.table_name\n'
      || E'      join pg_attribute ao on ao.attrelid = c.oid and ao.attname = ''organization_id'' and not ao.attnotnull and not ao.attisdropped loop\n'
      || E'    for v_rel in select x.attname::text as col, x.ref from (values (''branch_id'', ''branches''), (''reservation_id'', ''reservations''), (''conversation_id'', ''conversations'')) x(attname, ref)\n'
      || E'        where exists (select 1 from pg_attribute pa where pa.attrelid = t.reloid and pa.attname = x.attname and not pa.attisdropped) loop\n'
      || E'      execute format(''select count(*) from public.%I x where x.organization_id is null and x.%I in (select r.id from public.%I r where r.organization_id = $1%s)'', t.table_name, v_rel.col, v_rel.ref, case when v_rel.ref = ''conversations'' then '' or r.branch_id in (select b.id from public.branches b where b.organization_id = $1) or r.reservation_id in (select rs.id from public.reservations rs where rs.organization_id = $1)'' else '''' end) into n using p_org;\n'
      || E'      if n > 0 then raise exception ''EXIT: unattributed_rows % via % (%)'', t.table_name, v_rel.col, n using errcode = ''22023''; end if;\n'
      || E'    end loop;\n'
      || E'  end loop;\n  end;\n';
  nd := replace(d, anchor, blk || anchor);
  execute nd;
end $g$;
