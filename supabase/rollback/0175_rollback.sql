-- 0175 emergency rollback. Stop the staging frontend first. Realtime notices pause until a replacement is deployed.
-- Run only after reviewing backups and after rolling back newer migrations. Signals and ephemeral operator entries are intentionally discarded.
begin;
drop policy if exists rt_operator_select_reservations on public.reservations;
drop trigger if exists zz_rt_delete_signal on public.reservations;
drop trigger if exists zz_rt_insert_signal on public.reservations;
drop trigger if exists zz_rt_update_signal on public.reservations;
drop policy if exists rt_operator_select_rooms on public.rooms;
drop trigger if exists zz_rt_delete_signal on public.rooms;
drop trigger if exists zz_rt_insert_signal on public.rooms;
drop trigger if exists zz_rt_update_signal on public.rooms;
drop policy if exists rt_operator_select_conversations on public.conversations;
drop trigger if exists zz_rt_delete_signal on public.conversations;
drop trigger if exists zz_rt_insert_signal on public.conversations;
drop trigger if exists zz_rt_update_signal on public.conversations;
drop policy if exists rt_operator_select_conversation_messages on public.conversation_messages;
drop trigger if exists zz_rt_delete_signal on public.conversation_messages;
drop trigger if exists zz_rt_insert_signal on public.conversation_messages;
drop trigger if exists zz_rt_update_signal on public.conversation_messages;
drop policy if exists rt_operator_select_human_handoff_tickets on public.human_handoff_tickets;
drop trigger if exists zz_rt_delete_signal on public.human_handoff_tickets;
drop trigger if exists zz_rt_insert_signal on public.human_handoff_tickets;
drop trigger if exists zz_rt_update_signal on public.human_handoff_tickets;
drop policy if exists rt_operator_select_maintenance_tickets on public.maintenance_tickets;
drop trigger if exists zz_rt_delete_signal on public.maintenance_tickets;
drop trigger if exists zz_rt_insert_signal on public.maintenance_tickets;
drop trigger if exists zz_rt_update_signal on public.maintenance_tickets;
drop policy if exists rt_operator_select_housekeeping_tasks on public.housekeeping_tasks;
drop trigger if exists zz_rt_delete_signal on public.housekeeping_tasks;
drop trigger if exists zz_rt_insert_signal on public.housekeeping_tasks;
drop trigger if exists zz_rt_update_signal on public.housekeeping_tasks;
drop policy if exists rt_operator_select_financial_vouchers on public.financial_vouchers;
drop trigger if exists zz_rt_delete_signal on public.financial_vouchers;
drop trigger if exists zz_rt_insert_signal on public.financial_vouchers;
drop trigger if exists zz_rt_update_signal on public.financial_vouchers;
drop policy if exists rt_operator_select_realtime_deletes on public.realtime_deletes;
drop policy if exists rt_operator_select_branches on public.branches;
drop trigger if exists zz_rt_delete_signal on public.branches;
drop trigger if exists zz_rt_insert_signal on public.branches;
drop trigger if exists zz_rt_update_signal on public.branches;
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
end $function$

;
CREATE OR REPLACE FUNCTION public.fn_hotel_exit_delete(p_org uuid, p_confirm_name text, p_confirm_id text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_actor uuid := fn_hotel_exit_owner(p_org);
        v_org organizations%rowtype; a hotel_exit_archives%rowtype;
        t record; n bigint; v_removed jsonb := '{}'; v_total bigint := 0;
        v_auth uuid[]; v_verify jsonb;
begin
  select * into v_org from organizations where id = p_org;
  if v_org.id is null then raise exception 'NOT_FOUND'; end if;
  if v_org.exited_at is not null then raise exception 'EXIT: already_exited'; end if;
  perform pg_advisory_xact_lock(hashtext('hotel-exit:' || p_org::text));
  -- the documented order is export, suspend, delete; and the confirmation is the hotel's exact name and its id
  if v_org.platform_status <> 'suspended' then raise exception 'EXIT: not_suspended'; end if;
  if p_confirm_name is null or p_confirm_name <> v_org.name_ar
     or p_confirm_id is null or p_confirm_id <> p_org::text then
    raise exception 'EXIT: confirmation_mismatch' using errcode = '22023';
  end if;
  select * into a from hotel_exit_archives
   where organization_id = p_org and status = 'completed' order by requested_at desc limit 1;
  if a.id is null then raise exception 'EXIT: export_required'; end if;
  v_verify := fn_hotel_exit_verify(a.id);
  if not (v_verify->>'ok')::boolean then
    raise exception 'EXIT: export_stale — the hotel changed or the copy was tampered with (%); export again before deleting', v_verify->'mismatches';
  end if;

  -- 0170G: rows of this hotel that no organization_id names are neither archived nor counted; refuse before anything is deleted
  declare v_rel record; begin
  for t in select c.relname::text as table_name, c.oid as reloid from fn_hotel_exit_tables() ft join pg_class c on c.relnamespace = 'public'::regnamespace and c.relname = ft.table_name
      join pg_attribute ao on ao.attrelid = c.oid and ao.attname = 'organization_id' and not ao.attnotnull and not ao.attisdropped loop
    for v_rel in select x.attname::text as col, x.ref from (values ('branch_id', 'branches'), ('reservation_id', 'reservations'), ('conversation_id', 'conversations')) x(attname, ref)
        where exists (select 1 from pg_attribute pa where pa.attrelid = t.reloid and pa.attname = x.attname and not pa.attisdropped) loop
      execute format('select count(*) from public.%I x where x.organization_id is null and x.%I in (select r.id from public.%I r where r.organization_id = $1%s)', t.table_name, v_rel.col, v_rel.ref, case when v_rel.ref = 'conversations' then ' or r.branch_id in (select b.id from public.branches b where b.organization_id = $1) or r.reservation_id in (select rs.id from public.reservations rs where rs.organization_id = $1)' else '' end) into n using p_org;
      if n > 0 then raise exception 'EXIT: unattributed_rows % via % (%)', t.table_name, v_rel.col, n using errcode = '22023'; end if;
    end loop;
  end loop;
  end;
  -- support grants name a staff member of the hotel: they leave first (their record is in the archive and in
  -- the immutable platform_events)
  delete from platform_support_grants where organization_id = p_org;
  get diagnostics n = row_count; v_removed := v_removed || jsonb_build_object('platform_support_grants', n); v_total := v_total + n;

  select array_agg(auth_user_id) into v_auth from staff_profiles where organization_id = p_org and auth_user_id is not null
     and auth_user_id not in (select po.auth_user_id from platform_operators po);   -- 0167: an operator keeps the sign-in even if also staff here

  perform set_config('app.hotel_exit', 'on', true);   -- the last-owner guard's single sanctioned exception, this delete only
  for t in select * from fn_hotel_exit_tables() where not retained loop
    execute format('delete from public.%I where organization_id = $1', t.table_name) using p_org;
    get diagnostics n = row_count;
    if n <> ((a.manifest->'tables'->t.table_name->>'rows')::bigint) then
      raise exception 'EXIT: count_drift % (% <> %)', t.table_name, n, a.manifest->'tables'->t.table_name->>'rows';
    end if;
    v_removed := v_removed || jsonb_build_object(t.table_name, n); v_total := v_total + n;
  end loop;
  perform set_config('app.hotel_exit', 'off', true);

  -- the hotel's auth accounts: their sessions and refresh tokens, then the users themselves — never looked up
  -- by e-mail, only by the staff rows just archived; an account that somehow still serves another hotel stays
  if v_auth is not null then
    delete from auth.refresh_tokens where user_id in (select unnest(v_auth)::text);
    delete from auth.sessions where user_id in (select unnest(v_auth));
    delete from auth.users u where u.id in (select unnest(v_auth))
      and not exists (select 1 from staff_profiles sp where sp.auth_user_id = u.id);
    get diagnostics n = row_count; v_removed := v_removed || jsonb_build_object('auth_users', n);
  end if;

  -- the registry row stays as a tombstone: slug kept (so nobody reuses it), personal content scrubbed
  update organizations set exited_at = now(), exit_archive_id = a.id,
    name_en = null, license_number = null, license_status = 'exited', guest_site_url = null,
    logo_mime = null, logo_bytes = null, logo_sha256 = null, updated_at = now()
  where id = p_org;
  update hotel_exit_archives set status = 'deleted' where id = a.id;

  perform fn_platform_audit(p_org, 'hotel.exit_deleted', null,
    jsonb_build_object('archive_id', a.id, 'rows', v_total, 'retained', jsonb_build_object('audit_events', true, 'platform_events', true)));
  return jsonb_build_object('ok', true, 'archive_id', a.id, 'rows_removed', v_total, 'removed', v_removed);
end $function$

;
CREATE OR REPLACE FUNCTION public.fn_end_sessions(p_user uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare n int := 0;
begin
  if p_user is null then return 0; end if;
  update auth.sessions set not_after = now(), updated_at = now() where user_id = p_user and (not_after is null or not_after > now());
  get diagnostics n = row_count;
  update auth.refresh_tokens set revoked = true, updated_at = now() where user_id = p_user::text and coalesce(revoked, false) = false;
  return n;
end $function$

;
drop function fn_rt_operator_orgs();
drop function fn_operator_realtime_enter(uuid);
drop function fn_operator_realtime_leave(uuid);
drop function fn_rt_delete_signal();
drop function fn_rt_message_delete_signal();
drop function fn_rt_branch_delete_signal();
delete from platform_activity_inventory where table_name='realtime_deletes';
drop table realtime_deletes;
drop table platform_operator_realtime_entries;
-- Publication flags require the pre-apply snapshot, not a guessed default. The preflight generates and tests the exact restore command.
commit;
