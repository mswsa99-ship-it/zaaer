-- Refuse before any DDL even when a caller fails to use --single-transaction.
do $$ begin
  if exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and (schemaname <> 'public' or tablename <> all(array['realtime_deletes']))) then raise exception '0175: unexpected table in supabase_realtime, refusing publication-wide change'; end if;
end $$;
-- 0175 (FORWARD COMPATIBILITY, RECONSTRUCTED; not the lost 0168). Same realtime behaviour as the lost 0168 (sha256 7506b8eb...325b, kept as evidence only),
-- rebuilt on the replacement 0167 identity (staff_profiles.is_system hidden owner row, platform_operators.is_active, fn_session_alive) instead of
-- platform_operator_entries / is_platform_synthetic, which do not exist. It does not redefine any 0167 function and does not reuse timestamp 20261129160000.
--
-- Reconstructed differences from the lost 0168:
--  1. fn_rt_operator_orgs() reads a new explicit table, platform_operator_realtime_entries (operator, hotel, entered_at, left_at), not the request header:
--     Realtime evaluates row policies with the user's token only and never sees x-operator-hotel. The client records an entry with
--     fn_operator_realtime_enter(org) after fn_operator_enter(org), and ends it with fn_operator_realtime_leave(org) (null = every hotel).
--  2. The operator branch is still SELECT-only and still applies only when no request headers exist (a realtime evaluation); PostgREST always sets
--     them, so REST reads and writes through the API are unchanged.
--  3. A hotel qualifies only while: active operator, live session (fn_session_alive, so an operator who is also staff of a suspended hotel still works),
--     an entry with left_at null, the hotel not exited, and its hidden system owner row existing.
--  4. The hotel-exit change (lost 0168 X1) patches fn_hotel_exit_tables / fn_hotel_exit_delete in place with exact-anchor replacements that fail loudly
--     if the function shape differs, instead of copying whole 0102/0107 bodies over later definitions.
-- Delete-signal logic is recovered; publication safety checks and the forward compatibility layer are reconstructed.
do $g$ begin
  if to_regclass('public.platform_operators') is null
     or not exists (select 1 from information_schema.columns where table_schema='public' and table_name='staff_profiles' and column_name='is_system')
     or not exists (select 1 from information_schema.columns where table_schema='public' and table_name='platform_operators' and column_name='is_active')
     or to_regprocedure('public.fn_session_alive()') is null
     or to_regprocedure('public.fn_operator_enter(uuid)') is null
    then raise exception '0175: the replacement 0167 operator identity (platform_operators.is_active, staff_profiles.is_system, fn_session_alive, fn_operator_enter) must exist first'; end if;
end $g$;

create table if not exists platform_operator_realtime_entries(
  operator_user_id uuid not null,
  organization_id uuid not null references organizations(id) on delete cascade,
  entered_at timestamptz not null default now(),
  left_at timestamptz,
  primary key (operator_user_id, organization_id));
alter table platform_operator_realtime_entries enable row level security;
revoke all on platform_operator_realtime_entries from public, anon, authenticated;
grant select, insert, update, delete on platform_operator_realtime_entries to service_role;

create or replace function fn_operator_realtime_enter(p_org uuid) returns jsonb language plpgsql security definer set search_path=public as $$
begin
  if auth.uid() is null or not fn_session_alive()
     or not exists (select 1 from platform_operators po where po.auth_user_id = auth.uid() and po.is_active)
    then raise exception 'FORBIDDEN: platform operator required' using errcode = '42501'; end if;
  if not exists (select 1 from organizations where id = p_org and exited_at is null) then raise exception 'NOT_FOUND: hotel'; end if;
  perform fn_operator_enter(p_org); -- shares the audited hotel-entry path
  insert into platform_operator_realtime_entries(operator_user_id, organization_id) values (auth.uid(), p_org)
   on conflict (operator_user_id, organization_id) do update set entered_at = now(), left_at = null;
  return jsonb_build_object('ok', true, 'organization_id', p_org);
end $$;
revoke all on function fn_operator_realtime_enter(uuid) from public, anon;
grant execute on function fn_operator_realtime_enter(uuid) to authenticated;

create or replace function fn_operator_realtime_leave(p_org uuid default null) returns jsonb language plpgsql security definer set search_path=public as $$
declare n int;
begin
  if auth.uid() is null then raise exception 'FORBIDDEN' using errcode = '42501'; end if;
  update platform_operator_realtime_entries set left_at = now()
   where operator_user_id = auth.uid() and left_at is null and (p_org is null or organization_id = p_org);
  get diagnostics n = row_count;
  return jsonb_build_object('ok', true, 'left', n);
end $$;
revoke all on function fn_operator_realtime_leave(uuid) from public, anon;
grant execute on function fn_operator_realtime_leave(uuid) to authenticated;

-- the hotels this operator may receive live updates for (SELECT policies below; realtime evaluation only)
create or replace function fn_rt_operator_orgs() returns setof uuid language sql stable security definer set search_path=public as $$
 select e.organization_id from platform_operator_realtime_entries e
 where coalesce(nullif(current_setting('request.headers',true),''),'')='' and auth.uid() is not null
   and e.operator_user_id=auth.uid() and e.left_at is null and e.entered_at > now() - interval '12 hours'
   and exists(select 1 from platform_operators po where po.auth_user_id=auth.uid() and po.is_active)
   and exists(select 1 from organizations o where o.id=e.organization_id and o.exited_at is null)
   and exists(select 1 from staff_profiles sp where sp.organization_id=e.organization_id and sp.is_system)
   and fn_session_alive()
$$;
revoke all on function fn_rt_operator_orgs() from public,anon;
grant execute on function fn_rt_operator_orgs() to authenticated;

-- Deleted rows are not pushed (publish = insert, update below), so a screen would keep showing a removed row. Instead every committed
-- DELETE writes one content-free signal row per hotel and branch and statement: no business id, no payload, only where and when.
-- The signal is readable by exactly the people who may read the source table's rows (same hotel, branch and page rules, copied from the
-- source policies; tests/sql compares them), and by an operator inside an entered hotel (the same fence).
create table if not exists realtime_deletes(
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references organizations(id) on delete cascade,
  branch_id uuid references branches(id) on delete cascade,
  source text not null check (source in ('reservations','rooms','conversations','conversation_messages','human_handoff_tickets','maintenance_tickets','housekeeping_tasks','financial_vouchers','branches')),
  created_at timestamptz not null default now());
create index if not exists realtime_deletes_created_idx on realtime_deletes(created_at);
alter table realtime_deletes drop constraint if exists realtime_deletes_source_check;
alter table realtime_deletes add constraint realtime_deletes_source_check check (source in ('reservations','rooms','conversations','conversation_messages','human_handoff_tickets','maintenance_tickets','housekeeping_tasks','financial_vouchers','branches'));
alter table realtime_deletes enable row level security;
create or replace trigger zz_hotel_pointers after insert or update of branch_id, organization_id on public.realtime_deletes
  for each row execute function fn_hotel_pointers('branch_id', 'branches');
revoke all on realtime_deletes from public, anon, authenticated;
grant select on realtime_deletes to authenticated;
-- Realtime answers an anon socket with an "Unauthorized" envelope for every row of a published table that anon has no privilege on at all, which would tell any
-- unauthenticated socket when a delete happened in any hotel. One key column makes the access check pass; with row security on and no anon policy no row is delivered or readable (REST: [] for id,
-- permission denied for every other column).
grant select (id) on realtime_deletes to anon;
grant select, insert, delete on realtime_deletes to service_role;

-- the platform activity inventory (0165) must classify every table with an organization_id: a signal is a side effect, not staff data
insert into platform_activity_inventory(table_name, column_name, writer_class, included, note)
 values ('realtime_deletes','created_at','system',false,'content-free signal written by the delete triggers (0168); not account interaction')
 on conflict (table_name, column_name) do nothing;

-- Who may read a deleted-row signal: the source table's own staff rule, minus the hotel test (the policy asks the hotel first).
create or replace function fn_rt_delete_visible(p_source text, p_branch uuid) returns boolean language sql stable set search_path=public as $$
 select case p_source
  when 'reservations' then p_branch in (select fn_user_branch_ids()) and (select fn_page_read_gate(array['/admin/dashboard','/admin/reports','/staff/reservations/:id','/staff/arrivals','/staff/identity-verification','/staff/payments','/staff/access-approvals','/staff/dashboard','/staff/rooms','/staff/orders']))
  when 'rooms' then p_branch in (select fn_user_branch_ids()) and (select fn_page_read_gate(array['/admin/branches','/admin/dashboard','/admin/room-categories','/admin/rooms','/admin/structure','/staff/housekeeping','/staff/tickets']))
  when 'maintenance_tickets' then p_branch in (select fn_user_branch_ids()) and (select fn_page_read_gate(array['/staff/tickets']))
  when 'housekeeping_tasks' then p_branch in (select fn_user_branch_ids()) and (select fn_page_read_gate(array['/admin/facilities','/admin/task-types','/staff/housekeeping']))
  when 'financial_vouchers' then p_branch in (select fn_user_branch_ids()) and fn_sees_money() and (select fn_page_read_gate(array['/staff/payments']))
  when 'conversations' then ((((select fn_user_access_mode()) <> 'individual') and fn_has_role(variadic array['owner'::role_code,'manager'::role_code,'supervisor'::role_code])) or (select fn_page_read_grant(array['/staff/inbox']))) and (p_branch is null or p_branch in (select fn_user_branch_ids()))
  when 'conversation_messages' then ((((select fn_user_access_mode()) <> 'individual') and fn_has_role(variadic array['owner'::role_code,'manager'::role_code,'supervisor'::role_code])) or (select fn_page_read_grant(array['/staff/inbox']))) and (p_branch is null or p_branch in (select fn_user_branch_ids()))
  when 'human_handoff_tickets' then ((((select fn_user_access_mode()) <> 'individual') and fn_has_role(variadic array['owner'::role_code,'manager'::role_code,'supervisor'::role_code])) or (select fn_page_read_grant(array['/admin/dashboard','/admin/reports','/staff/tickets']))) and (p_branch is null or p_branch in (select fn_user_branch_ids()))
  when 'branches' then true   -- the branch list: every signed-in member of the hotel reads it (staff_read_branches)
  else false end
$$;
revoke all on function fn_rt_delete_visible(text,uuid) from public, anon;
grant execute on function fn_rt_delete_visible(text,uuid) to authenticated;
drop policy if exists staff_rt_deletes_select on realtime_deletes;
create policy staff_rt_deletes_select on realtime_deletes for select to authenticated
  using ((organization_id = (select fn_user_org_id())) and fn_rt_delete_visible(source, branch_id));

-- One statement-level trigger per source, ENABLE ALWAYS (a restore session with session_replication_role=replica must still signal).
-- It also removes signals older than one day, a bounded batch per statement, skipping rows another statement holds (no waiting, no deadlock).
create or replace function fn_rt_delete_signal() returns trigger language plpgsql security definer set search_path=public as $$
begin
 -- a hotel being removed entirely (0102 sets app.hotel_exit for that delete only): nobody is left to refresh, and a new signal would outlive the hotel
 if coalesce(current_setting('app.hotel_exit', true), '') = 'on' then return null; end if;
 insert into realtime_deletes(organization_id, branch_id, source)
  select distinct ot.organization_id, ot.branch_id, tg_table_name from ot
   where ot.organization_id is not null
     -- a cascading delete (hotel or branch removed) runs the child delete after the parent row is gone: no signal can point at it
     and exists (select 1 from organizations o where o.id = ot.organization_id)
     and (ot.branch_id is null or exists (select 1 from branches b where b.id = ot.branch_id));
 delete from realtime_deletes where id in (select id from realtime_deletes where created_at < now() - interval '1 day' order by id limit 200 for update skip locked);
 return null;
end $$;
revoke all on function fn_rt_delete_signal() from public, anon, authenticated;
-- A message is read through its conversation's branch (staff_msg_select), and a conversation can be moved to another branch while the message keeps its old one:
-- the signal takes the parent's branch while the parent exists (a cascade from the conversation: the parent is gone, the message's own branch is the fallback).
create or replace function fn_rt_message_delete_signal() returns trigger language plpgsql security definer set search_path=public as $$
begin
 if coalesce(current_setting('app.hotel_exit', true), '') = 'on' then return null; end if;
 insert into realtime_deletes(organization_id, branch_id, source)
  select distinct ot.organization_id,
         case when exists (select 1 from conversations c where c.id = ot.conversation_id) then (select c.branch_id from conversations c where c.id = ot.conversation_id) else ot.branch_id end,
         'conversation_messages'
   from ot
   where ot.organization_id is not null
     and exists (select 1 from organizations o where o.id = ot.organization_id)
     and (case when exists (select 1 from conversations c where c.id = ot.conversation_id) then (select c.branch_id from conversations c where c.id = ot.conversation_id) else ot.branch_id end is null
          or exists (select 1 from branches b where b.id = case when exists (select 1 from conversations c where c.id = ot.conversation_id) then (select c.branch_id from conversations c where c.id = ot.conversation_id) else ot.branch_id end));
 delete from realtime_deletes where id in (select id from realtime_deletes where created_at < now() - interval '1 day' order by id limit 200 for update skip locked);
 return null;
end $$;
revoke all on function fn_rt_message_delete_signal() from public, anon, authenticated;

-- A removed branch changes every other screen's branch list. The branch row has no branch_id, so it has its own function: one signal per hotel, branch NULL.
create or replace function fn_rt_branch_delete_signal() returns trigger language plpgsql security definer set search_path=public as $$
begin
 if coalesce(current_setting('app.hotel_exit', true), '') = 'on' then return null; end if;
 insert into realtime_deletes(organization_id, branch_id, source)
  select distinct ot.organization_id, null::uuid, 'branches' from ot where ot.organization_id is not null and exists (select 1 from organizations o where o.id = ot.organization_id);
 return null;
end $$;
revoke all on function fn_rt_branch_delete_signal() from public, anon, authenticated;
drop trigger if exists zz_rt_delete_signal on branches;
create trigger zz_rt_delete_signal after delete on branches referencing old table as ot for each statement execute function fn_rt_branch_delete_signal();
alter table branches enable always trigger zz_rt_delete_signal;

do $$ declare t text;
begin
 foreach t in array array['reservations','rooms','conversations','conversation_messages','human_handoff_tickets','maintenance_tickets','housekeeping_tasks','financial_vouchers'] loop
  execute format('drop trigger if exists zz_rt_delete_signal on %I',t);
  execute format('create trigger zz_rt_delete_signal after delete on %I referencing old table as ot for each statement execute function fn_rt_delete_signal()',t);
  execute format('alter table %I enable always trigger zz_rt_delete_signal',t);
 end loop;
end $$;
drop trigger if exists zz_rt_delete_signal on conversation_messages;
create trigger zz_rt_delete_signal after delete on conversation_messages referencing old table as ot for each statement execute function fn_rt_message_delete_signal();
alter table conversation_messages enable always trigger zz_rt_delete_signal;

do $$ declare t text;
begin
 foreach t in array array['reservations','rooms','conversations','conversation_messages','human_handoff_tickets','maintenance_tickets','housekeeping_tasks','financial_vouchers','realtime_deletes','branches'] loop
  execute format('drop policy if exists %I on %I','rt_operator_select_'||t,t);
  if t='realtime_deletes' then execute format('create policy %I on %I for select to authenticated using (organization_id in (select fn_rt_operator_orgs()))','rt_operator_select_'||t,t); end if;
 end loop;
 -- Publish only content-free invalidation rows, never business-table payloads.
 if exists (select 1 from pg_publication where pubname='supabase_realtime') then
  alter publication supabase_realtime set (publish = 'insert, update');
  alter publication supabase_realtime set table public.realtime_deletes;
 end if;
end $$;

-- The same content-free invalidation covers INSERT/UPDATE. Transition aliases intentionally match the existing signal functions.
do $$ declare t text; f text; begin
 foreach t in array array['reservations','rooms','conversations','conversation_messages','human_handoff_tickets','maintenance_tickets','housekeeping_tasks','financial_vouchers','branches'] loop
  f:=case t when 'branches' then 'fn_rt_branch_delete_signal' when 'conversation_messages' then 'fn_rt_message_delete_signal' else 'fn_rt_delete_signal' end;
  execute format('drop trigger if exists zz_rt_insert_signal on public.%I',t);
  execute format('drop trigger if exists zz_rt_update_signal on public.%I',t);
  execute format('create trigger zz_rt_insert_signal after insert on public.%I referencing new table as ot for each statement execute function %I()',t,f);
  execute format('create trigger zz_rt_update_signal after update on public.%I referencing new table as ot for each statement execute function %I()',t,f);
  execute format('alter table public.%I enable always trigger zz_rt_insert_signal',t);
  execute format('alter table public.%I enable always trigger zz_rt_update_signal',t);
 end loop;
end $$;

-- ---------------------------------------------------------------------------
-- Hotel exit and the delete signals (lost 0168 X1, rebuilt as guarded in-place patches). A signal is ephemeral and any statement in any hotel may clean
-- expired ones, so counting it in an archive makes a hotel's export go stale because of an unrelated hotel's delete. The catalog leaves realtime_deletes
-- (and the operator entry table) out, and the exit delete removes the hotel's own rows of both explicitly before the tombstone. Each replacement asserts
-- exactly one anchor match; if a later migration changed the function shape this fails loudly instead of overwriting it.
do $x$ declare d text; o text; n text;
begin
  d := pg_get_functiondef('public.fn_hotel_exit_tables()'::regprocedure);
  if d not like '%realtime_deletes%' then
    o := '''hotel_exit_archives'', ''hotel_exit_rows'', ''hotel_exit_restore_jobs'')';
    if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception '0175: fn_hotel_exit_tables shape'; end if;
    execute replace(d, o, '''hotel_exit_archives'', ''hotel_exit_rows'', ''hotel_exit_restore_jobs'', ''realtime_deletes'', ''platform_operator_realtime_entries'')');
  end if;
  d := pg_get_functiondef('public.fn_hotel_exit_delete(uuid,text,text)'::regprocedure);
  if d not like '%realtime_deletes%' then
    o := '  perform set_config(''app.hotel_exit'', ''off'', true);';
    if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception '0175: fn_hotel_exit_delete shape'; end if;
    n := E'  -- 0175: the hotel''s delete signals and operator live-update entries are ephemeral and not part of the archive; they leave with the hotel\n'
      || E'  delete from public.realtime_deletes where organization_id = p_org;\n'
      || E'  get diagnostics n = row_count; v_removed := v_removed || jsonb_build_object(''realtime_deletes'', n);\n'
      || E'  delete from public.platform_operator_realtime_entries where organization_id = p_org;\n';
    execute replace(d, o, n || o);
  end if;
end $x$;

insert into platform_activity_inventory(table_name,column_name,writer_class,included,note) values
 ('realtime_deletes','created_at','system',false,'content-free delete signal; causal action counted elsewhere')
on conflict(table_name,column_name) do nothing;

-- End-session revocation is server-side as well as the explicit sign-out client call.
do $s$ declare d text; o text := '  if p_user is null then return 0; end if;'; begin
 d:=pg_get_functiondef('public.fn_end_sessions(uuid)'::regprocedure);
 if (length(d)-length(replace(d,o,'')))/length(o)<>1 then raise exception '0175: fn_end_sessions shape'; end if;
 execute replace(d,o,o||E'\n  update public.platform_operator_realtime_entries set left_at=now() where operator_user_id=p_user and left_at is null;');
end $s$;
