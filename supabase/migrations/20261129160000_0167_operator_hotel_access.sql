-- 0167 (NEW implementation, local candidate, not accepted): the platform operator enters any hotel with the owner's rights, invisible to the hotel.
-- Source (user originals, Asia/Riyadh, 29 Nov 2026, verified by the lead from the chat history): 20:57:16, 20:58:53, 22:35:28, 22:36:24. This text is a reference, not authority.
-- Design (reviewed in writing, not yet accepted): the operator reuses the owner path. Authority is the caller's own active platform_operators entry; the
-- request header x-operator-hotel only SELECTS the hotel (a client-settable value is never authority). A real, active staff row of a non-suspended hotel
-- always wins. Per hotel one hidden system staff row («إدارة النظام», is_system, inactive, no login) is the acting identity, so the existing owner checks,
-- audit actor and pointer checks work unchanged. Every audit row written in operator context carries the true operator in details.operator_user.
-- Unchanged: issued-document rules (0166), immutable audit and platform_events, the last-owner guard, hotel-exit confirmations, support grants (0082) with the hotel
-- person as approver. No trigger bypass, no new keys.
do $g$ declare r record; begin
  for r in select * from (values
    ('public.fn_user_org_id()','91325642630cb3f5b13c1b938c9eef36'), ('public.fn_current_role()','3eaa4967db2221c69cd6088791ad960e'),
    ('public.fn_staff_id()','2624b8feb2bc7d80b730269439eb67ed'), ('public.fn_is_staff()','662baf5285b210e437e568f43f7c8451'),
    ('public.fn_is_member(uuid,uuid)','df72900dcac80f0d402ca0e1c1938908'), ('public.fn_my_profile()','12e11f04ae2ab0e2973b41501a248769'),
    ('public.fn_admin_staff_list()','2a0fcff926e1d339539b6eadee4b84eb'), ('public.fn_audit_enrich()','056f360bd98d38a27c58d6e6593b9a31')) v(f, h) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) <> r.h then raise exception '0167: % is not in the develop 49cb24c form', r.f; end if;
  end loop;
end $g$;

-- ---------------------------------------------------------------- the hidden system staff row
alter table staff_profiles add column if not exists is_system boolean not null default false;
grant select (is_system) on staff_profiles to authenticated;  -- 0155 column grants: a new column is invisible to the app role until granted; the flag is not sensitive and the policy already hides system rows
do $$ begin
  alter table staff_profiles add constraint staff_profiles_system_shape check (not is_system or (not is_active and auth_user_id is null and role = 'owner'));
exception when duplicate_object then null; end $$;
create unique index if not exists uniq_staff_system_per_org on staff_profiles(organization_id) where is_system;

create or replace function fn_ensure_system_staff(p_org uuid) returns void language sql security definer set search_path = public as $$
  insert into staff_profiles(organization_id, full_name, email, role, is_active, is_system, created_at)
  select o.id, 'إدارة النظام', 'system-' || o.id::text || '@operator.invalid', 'owner', false, true, o.created_at from organizations o where o.id = p_org
  on conflict (organization_id) where is_system do nothing;   -- created_at is the hotel's own: the row never reads as fresh staff activity (0165 counts staff created_at)
$$;
revoke all on function fn_ensure_system_staff(uuid) from public, anon, authenticated;
select fn_ensure_system_staff(id) from organizations;
create or replace function fn_trg_org_system_staff() returns trigger language plpgsql security definer set search_path = public as $$
begin perform fn_ensure_system_staff(new.id); return new; end $$;
revoke all on function fn_trg_org_system_staff() from public, anon, authenticated;
drop trigger if exists zz_org_system_staff on organizations;
create trigger zz_org_system_staff after insert on organizations for each row execute function fn_trg_org_system_staff();

-- the system row cannot be changed, reactivated, renamed, re-roled or deleted by any route (the hotel exit deletes it with the hotel)
create or replace function fn_guard_system_staff() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'DELETE' then
    if old.is_system and coalesce(current_setting('app.hotel_exit', true), '') <> 'on' and exists (select 1 from organizations o where o.id = old.organization_id)
      then raise exception 'SYSTEM_STAFF_PROTECTED' using errcode = '42501'; end if;
    return old;
  end if;
  if old.is_system then raise exception 'SYSTEM_STAFF_PROTECTED' using errcode = '42501'; end if;
  if new.is_system then raise exception 'SYSTEM_STAFF_PROTECTED' using errcode = '42501'; end if;
  return new;
end $$;
revoke all on function fn_guard_system_staff() from public, anon, authenticated;
drop trigger if exists zz_guard_system_staff on staff_profiles;
create trigger zz_guard_system_staff before update or delete on staff_profiles for each row execute function fn_guard_system_staff();
alter table staff_profiles enable always trigger zz_guard_system_staff;   -- replica-mode loads and restores do not skip it
create or replace function fn_guard_system_staff_link() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if exists (select 1 from staff_profiles s where s.id = new.staff_id and s.is_system) then raise exception 'SYSTEM_STAFF_PROTECTED' using errcode = '42501'; end if;
  return new;
end $$;
revoke all on function fn_guard_system_staff_link() from public, anon, authenticated;
drop trigger if exists zz_guard_system_staff_link on branch_memberships;
create trigger zz_guard_system_staff_link before insert or update on branch_memberships for each row execute function fn_guard_system_staff_link();
alter table branch_memberships enable always trigger zz_guard_system_staff_link;
drop trigger if exists zz_guard_system_staff_link on staff_page_access;
create trigger zz_guard_system_staff_link before insert or update on staff_page_access for each row execute function fn_guard_system_staff_link();
alter table staff_page_access enable always trigger zz_guard_system_staff_link;

-- ---------------------------------------------------------------- operator context
-- the live session part of fn_session_ok WITHOUT the staff-suspension clause: an operator who is also staff of a suspended hotel is still an operator
create or replace function fn_session_alive() returns boolean language sql stable security definer set search_path = public as $$
  select case when auth.uid() is null then false
              when coalesce(auth.jwt()->>'session_id','') !~ '^[0-9a-fA-F-]{36}$' then true
              else exists(select 1 from auth.sessions s where s.id = (auth.jwt()->>'session_id')::uuid and (s.not_after is null or s.not_after > now())) end
$$;
-- the hotel the operator asked for on THIS request: an active allowlist entry, a live session, one canonical uuid, an existing hotel that has not exited. Else null.
create or replace function fn_operator_hotel() returns uuid language sql stable security definer set search_path = public as $$
  -- the header is checked first and alone: a request without it (every ordinary staff call) does no table read here; the cast runs only for a canonical value
  select case when coalesce(current_setting('request.headers', true), '') like '%x-operator-hotel%'   -- cheap string test first: ordinary requests stop here
               and fn_request_header('x-operator-hotel') ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
              then (select o.id from organizations o
                     where o.id = (case when fn_request_header('x-operator-hotel') ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' then fn_request_header('x-operator-hotel')::uuid end)
                       and o.exited_at is null
                       and fn_session_alive()
                       and exists (select 1 from platform_operators po where po.auth_user_id = auth.uid() and po.is_active))
         end
$$;
revoke all on function fn_session_alive(), fn_operator_hotel() from public, anon, authenticated;

-- ordinary requests carry no operator header: this inlinable wrapper stops them on a string test before the SECURITY DEFINER call
create or replace function fn_op_hotel_fast() returns uuid language sql stable set search_path = public as $$
  select case when coalesce(current_setting('request.headers', true), '') like '%x-operator-hotel%' then fn_operator_hotel() end
$$;
revoke all on function fn_op_hotel_fast() from public, anon, authenticated;
create or replace function fn_user_org_id() returns uuid language sql stable security definer set search_path = public as $$
  select coalesce(fn_op_hotel_fast(), (select organization_id from staff_profiles where auth_user_id = auth.uid() and is_active and fn_session_ok() limit 1));
$$;
create or replace function fn_current_role() returns role_code language sql stable security definer set search_path = public as $$
  select coalesce(case when fn_op_hotel_fast() is not null then 'owner'::role_code end,
                  (select role from staff_profiles where auth_user_id = auth.uid() and is_active and fn_session_ok() limit 1));
$$;
create or replace function fn_staff_id() returns uuid language sql stable security definer set search_path = public as $$
  select coalesce((select s.id from staff_profiles s where s.is_system and s.organization_id = fn_op_hotel_fast()),
                  (select id from staff_profiles where auth_user_id = auth.uid() and is_active and fn_session_ok() limit 1));
$$;
create or replace function fn_is_staff() returns boolean language sql stable security definer set search_path = public, extensions as $$
  select exists(select 1 from staff_profiles where auth_user_id = auth.uid() and is_active) or fn_op_hotel_fast() is not null;
$$;
create or replace function fn_is_member(p_staff uuid, p_branch uuid) returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from staff_profiles s where s.id = p_staff and s.is_active and s.role = 'owner'
                   and s.organization_id = (select organization_id from branches where id = p_branch))
      or exists (select 1 from branch_memberships m join staff_profiles s on s.id = m.staff_id
                   where m.staff_id = p_staff and m.branch_id = p_branch and m.removed_at is null and s.is_active)
      or exists (select 1 from staff_profiles s where s.id = p_staff and s.is_system
                   and s.organization_id = (select organization_id from branches where id = p_branch) and s.organization_id = fn_op_hotel_fast());
$$;
create or replace function fn_my_profile() returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce((select to_jsonb(p) from (select id, auth_user_id, organization_id, full_name, email, phone, role, is_active
                                             from staff_profiles where is_system and organization_id = fn_op_hotel_fast()) p),
                  (select to_jsonb(p) from (select id, auth_user_id, organization_id, full_name, email, phone, role, is_active
                                             from staff_profiles where auth_user_id = auth.uid()) p));
$$;
-- the staff screen never lists the system row
do $r$ declare d text := pg_get_functiondef('public.fn_admin_staff_list()'::regprocedure); o text := 'from staff_profiles s where s.organization_id = fn_user_org_id()), ''[]''::jsonb)';
begin
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception '0167: fn_admin_staff_list shape'; end if;
  execute replace(d, o, 'from staff_profiles s where s.organization_id = fn_user_org_id() and not s.is_system), ''[]''::jsonb)');
end $r$;
-- the hotel's own people read policy never shows it either
do $p$ begin
  if (select count(*) from pg_policy where polname = 'staff_read_profiles' and polrelid = 'public.staff_profiles'::regclass and polcmd = 'r' and polroles = array['authenticated'::regrole]::oid[]
        and pg_get_expr(polqual, polrelid) = '((auth_user_id = auth.uid()) OR ((organization_id = fn_user_org_id()) AND ( SELECT fn_page_read_gate(ARRAY[''/staff/housekeeping''::text]) AS fn_page_read_gate)))') <> 1
  then raise exception '0167: staff_read_profiles shape'; end if;
end $p$;
drop policy staff_read_profiles on staff_profiles;
create policy staff_read_profiles on staff_profiles for select to authenticated
  using ((auth_user_id = auth.uid()) or ((organization_id = fn_user_org_id()) and not is_system and (select fn_page_read_gate(array['/staff/housekeeping']))));

-- ---------------------------------------------------------------- audit: the true operator on every row written in operator context; never accepted from a caller
create or replace function fn_in_operator_context() returns boolean language sql stable security definer set search_path = public as $$
  select fn_operator_hotel() is not null;   -- an active operator who names a hotel in the header acts as the operator there, even when the same login is also staff elsewhere (or here)
$$;
revoke all on function fn_in_operator_context() from public, anon, authenticated;
do $r$ declare d text := pg_get_functiondef('public.fn_audit_enrich()'::regprocedure); o text := E'  new.result := coalesce(new.result, ''success'');\n';
begin
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception '0167: fn_audit_enrich shape'; end if;
  execute replace(d, o, o || E'  -- 0167: operator_user is written only here; a caller-supplied key is removed in every context\n'
    || E'  if new.details is not null and jsonb_typeof(new.details) = ''object'' then new.details := new.details - ''operator_user''; end if;\n'
    || E'  if fn_in_operator_context() then new.details := coalesce(case when jsonb_typeof(new.details) = ''object'' then new.details end, ''{}''::jsonb) || jsonb_build_object(''operator_user'', auth.uid()); end if;\n');
end $r$;

-- ---------------------------------------------------------------- entering a hotel (the operator's own record, once per operator, hotel and day)
create or replace function fn_operator_enter(p_org uuid) returns jsonb language plpgsql security definer set search_path = public as $$
declare o organizations%rowtype;
begin
  if auth.uid() is null or not fn_session_alive() or not exists (select 1 from platform_operators po where po.auth_user_id = auth.uid() and po.is_active)
    then raise exception 'FORBIDDEN: platform operator required' using errcode = '42501'; end if;
  select * into o from organizations where id = p_org and exited_at is null;
  if not found then raise exception 'NOT_FOUND: hotel'; end if;
  if not exists (select 1 from platform_events e where e.actor_user_id = auth.uid() and e.organization_id = p_org and e.action = 'operator.hotel_enter'
                    and e.created_at >= date_trunc('day', now())) then
    perform fn_platform_audit(p_org, 'operator.hotel_enter', null, '{}'::jsonb);
  end if;
  return jsonb_build_object('ok', true, 'organization_id', o.id, 'name_ar', o.name_ar);
end $$;
revoke all on function fn_operator_enter(uuid) from public, anon;
grant execute on function fn_operator_enter(uuid) to authenticated;

-- ---------------------------------------------------------------- support grants stay the hotel person's consent
-- approved_by is the hotel person who agrees; an operator acting through the owner path must not approve (or end) a grant, so both refuse operator context.
do $r$ declare d text; o text; n text;
begin
  if md5(pg_get_functiondef('public.fn_platform_grant_support(uuid,text,integer)'::regprocedure)) <> '73048ba9094375e82e074561b15173d1'
     or md5(pg_get_functiondef('public.fn_platform_revoke_support(uuid)'::regprocedure)) <> '5a7484bcafa71fba816a5aa8c58ed6a5'
     then raise exception '0167: support grant functions are not in the develop 49cb24c form'; end if;
  o := E'begin\nif fn_current_role() is distinct from ''owner''::role_code';
  n := E'begin\nif fn_in_operator_context() then raise exception ''FORBIDDEN: a hotel person approves support access'' using errcode = ''42501''; end if;\nif fn_current_role() is distinct from ''owner''::role_code';
  d := pg_get_functiondef('public.fn_platform_grant_support(uuid,text,integer)'::regprocedure);
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception '0167: grant_support shape'; end if;
  execute replace(d, o, n);
  d := pg_get_functiondef('public.fn_platform_revoke_support(uuid)'::regprocedure);
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception '0167: revoke_support shape'; end if;
  execute replace(d, o, n);
end $r$;

-- ---------------------------------------------------------------- hotel exit: the operator reaches it through the owner path, and its sign-in survives
-- Owner checks of the effective exit functions (derived from the catalog: every exit function that joins staff_profiles on auth.uid() as owner):
-- fn_hotel_exit_owner (used by export, suspend and delete), fn_hotel_exit_verify and fn_hotel_exit_verify__impl. Restore checks requested_by = auth.uid(): the
-- operator who made the copy is the one who restores it, unchanged. A real owner of the hotel always passes as before; a foreign owner is still refused.
do $g$ begin
  if md5(pg_get_functiondef('public.fn_hotel_exit_owner(uuid)'::regprocedure)) <> 'bf8cfecdb84253d678efb5668a231f6f'
   or md5(pg_get_functiondef('public.fn_hotel_exit_verify(uuid)'::regprocedure)) <> '884d472f005d36004a0a1cebe3e45c57'
   or md5(pg_get_functiondef('public.fn_hotel_exit_verify__impl(uuid)'::regprocedure)) <> '3e7820a98071640bbc9c78d70c297c80'
   or md5(pg_get_functiondef('public.fn_hotel_exit_delete(uuid,text,text)'::regprocedure)) <> 'a83743da262f8d3394b60644d7c5bd47'
   or md5(pg_get_functiondef('public.fn_hotel_exit_restore(uuid,uuid,text)'::regprocedure)) <> '330b4273da4ea3d9b0ae0e9807276011'
  then raise exception '0167: the hotel exit functions are not in the develop 49cb24c form'; end if;
end $g$;
do $r$ declare d text; o text; n text; f text;
begin
  -- fn_hotel_exit_owner
  d := pg_get_functiondef('public.fn_hotel_exit_owner(uuid)'::regprocedure);
  o := E'  if v is null then raise exception ''FORBIDDEN: hotel owner required'' using errcode = ''42501''; end if;';
  n := E'  if v is null and fn_operator_hotel() = p_org then v := auth.uid(); end if;   -- 0167: the operator enters the hotel it named, through the owner path\n' || o;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception '0167: fn_hotel_exit_owner shape'; end if;
  execute replace(d, o, n);
  -- both verify bodies
  foreach f in array array['public.fn_hotel_exit_verify(uuid)', 'public.fn_hotel_exit_verify__impl(uuid)'] loop
    d := pg_get_functiondef(f::regprocedure);
    o := E'and sp.auth_user_id = auth.uid() and sp.role = ''owner'' and sp.is_active) then';
    n := E'and sp.auth_user_id = auth.uid() and sp.role = ''owner'' and sp.is_active)\n     and not (fn_session_alive() and exists(select 1 from platform_operators po where po.auth_user_id = auth.uid() and po.is_active)) then';   -- any active operator may verify any archive (an exited hotel cannot be entered)
    if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception '0167: % shape', f; end if;
    execute replace(d, o, n);
  end loop;
  -- restore: the account that made the copy, or any active platform operator (an archived hotel has no owner left and cannot be entered)
  d := pg_get_functiondef('public.fn_hotel_exit_restore(uuid,uuid,text)'::regprocedure);
  o := E'if a.requested_by is distinct from auth.uid() then raise exception';
  n := E'if a.requested_by is distinct from auth.uid() and not (fn_session_alive() and exists(select 1 from platform_operators po where po.auth_user_id = auth.uid() and po.is_active)) then raise exception';
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception '0167: fn_hotel_exit_restore shape'; end if;
  execute replace(d, o, n);
  -- delete: the hotel's staff auth accounts go, but never an account that is a platform operator
  d := pg_get_functiondef('public.fn_hotel_exit_delete(uuid,text,text)'::regprocedure);
  o := 'select array_agg(auth_user_id) into v_auth from staff_profiles where organization_id = p_org and auth_user_id is not null;';
  n := E'select array_agg(auth_user_id) into v_auth from staff_profiles where organization_id = p_org and auth_user_id is not null\n     and auth_user_id not in (select po.auth_user_id from platform_operators po);   -- 0167: an operator keeps the sign-in even if also staff here';
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception '0167: fn_hotel_exit_delete shape'; end if;
  execute replace(d, o, n);
end $r$;

-- ---------------------------------------------------------------- operator work is not the hotel's activity (0165)
-- 0165 reads "a staff action" as the newest audit row with an actor. Rows written in operator context have the system row as actor; counting them would keep
-- an abandoned hotel alive (no 48 h alert, the 30-day clock restarted) because the platform operator worked in it. They are excluded.
do $r$ declare d text := pg_get_functiondef('public.fn_platform_activity_refresh(boolean)'::regprocedure);
  o text := E'    select organization_id, max(created_at) from audit_events\n    where actor_id is not null group by 1;';
  n text := E'    select organization_id, max(created_at) from audit_events\n    where actor_id is not null and actor_id not in (select sp.id from staff_profiles sp where sp.is_system) group by 1;';
begin
  if md5(d) <> '7ef1110d8cda5b4f6f0fcebdc06310af' then raise exception '0167: fn_platform_activity_refresh is not in the 0165 form'; end if;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception '0167: fn_platform_activity_refresh shape'; end if;
  execute replace(d, o, n);
end $r$;
