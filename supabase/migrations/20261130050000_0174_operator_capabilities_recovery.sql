-- 0174 Recovered operator capabilities, adapted to the applied 0167 is_system model.
-- Reconstructed compatibility migration. No original identity helpers are replaced.
-- Source recovery and behavioural differences are documented in docs/OPERATOR_RECOVERY.md.
-- Audited operator-only reveal of a guest's own identity number and phone. Owners and every other role keep the masked
-- view; this changes nothing for them. Needs an active entry for the guest's hotel; the audit row names the guest row and
-- the fields revealed, never the values.
create or replace function fn_platform_reveal_guest(p_guest uuid) returns jsonb language plpgsql security definer set search_path=public,extensions as $$
declare g reservation_guests%rowtype; org uuid; n text;
begin
 if fn_operator_hotel() is null then raise exception 'FORBIDDEN: operator hotel scope required' using errcode='42501'; end if;
 select rg.* into g from reservation_guests rg join reservations r on r.id=rg.reservation_id where rg.id=p_guest and r.organization_id=fn_operator_hotel();
 if not found then raise exception 'NOT_FOUND'; end if;
 if g.identity_number_encrypted is not null then n:=pgp_sym_decrypt(g.identity_number_encrypted,fn_secret('identity_key')); end if;
 perform fn_platform_audit(fn_operator_hotel(),'operator.guest_revealed',null,jsonb_build_object('reservation_guest_id',p_guest,'fields',jsonb_build_array('identity_number','phone')));
 return jsonb_build_object('id',g.id,'full_name',g.full_name,'identity_type',g.identity_type,'identity_number',n,'identity_issue_number',g.identity_issue_number,'phone',g.phone);
end $$;
revoke all on function fn_platform_reveal_guest(uuid) from public,anon;
grant execute on function fn_platform_reveal_guest(uuid) to authenticated;

-- Changing a hotel member's login e-mail (the e-mail is the login). Two steps because the Auth account is changed by the
-- operator edge function with the Auth admin API: target (validate scope, read) then commit (profile e-mail, sessions, audit).
-- Login e-mail change by the operator (the e-mail is the login). Design: the DATABASE value is the single truth and every step
-- only ever moves Auth FORWARD to it; nothing is ever reverted to an older address, so a slow or repeated worker can only write
-- a value that is, or was, the truth. 1) fn_platform_staff_email_set changes the profile e-mail, ends the member's sessions and
-- audits, in ONE transaction under the member's row lock, and records that Auth still has to follow (platform_email_sync).
-- 2) The edge function puts Auth on the profile e-mail (Auth admin API). 3) fn_platform_staff_email_synced compares Auth's actual
-- e-mail (auth.users) with the profile e-mail and clears the record only when they are equal, and the edge function repeats
-- step 2 with the CURRENT profile e-mail until they are. A newer legitimate change simply moves the truth; an older worker's late
-- write is detected (drift) because Auth is compared with the profile whenever anyone looks, and repaired by the same step.
-- Limit that stays: the Auth admin API has no compare-and-swap, so a stale write that lands after the last comparison shows as
-- drift only when it is next looked at (fn_platform_staff_email_pending); it is never silent in the operator view and one repair
-- call fixes it.
create table if not exists platform_email_sync(
 staff_id uuid primary key references staff_profiles(id) on delete cascade,
 organization_id uuid not null,
 initiated_by uuid not null,
 old_email text not null,
 since timestamptz not null default now(),
 attempts int not null default 0,
 state text not null default 'open' check (state in ('open','closed')),
 closed_at timestamptz);
alter table platform_email_sync enable row level security;
revoke all on platform_email_sync from anon,authenticated;
grant select,insert,update,delete on platform_email_sync to service_role;
create or replace trigger zz_hotel_pointers after insert or update of staff_id,organization_id on platform_email_sync for each row execute function fn_hotel_pointers('staff_id','staff_profiles');

create or replace function fn_platform_staff_email_set(p_staff uuid,p_email text) returns jsonb language plpgsql volatile security definer set search_path=public as $$
declare s staff_profiles%rowtype; e text:=lower(btrim(coalesce(p_email,''))); y platform_email_sync%rowtype; old text;
begin
 if fn_operator_hotel() is null then raise exception 'FORBIDDEN: operator hotel scope required' using errcode='42501'; end if;
 select * into s from staff_profiles where id=p_staff and organization_id=fn_operator_hotel() and not is_system for update;
 if not found then raise exception 'NOT_FOUND'; end if;
 if s.role='owner' then raise exception 'FORBIDDEN: owner login requires owner-controlled recovery' using errcode='42501'; end if;
 if s.auth_user_id is not null and s.auth_user_id=auth.uid() then raise exception 'SELF_TARGET'; end if;
 if length(e)>254 or e !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' then raise exception 'VALIDATION: email'; end if;
 if lower(s.email)=e then
   -- already the truth: nothing to audit or revoke. If Auth differs, following the profile is a repair and goes through the same
   -- provenance gate (ours, or forced and audited): a repeat of the current address never overwrites a legitimate Auth change.
   if s.auth_user_id is not null and lower(coalesce((select u.email from auth.users u where u.id=s.auth_user_id),''))<>lower(s.email) then
     perform fn_platform_staff_email_repair_begin(s.id,false);
   end if;
   return jsonb_build_object('staff_id',s.id,'auth_user_id',s.auth_user_id,'email',s.email,'changed',false);
 end if;
 if exists(select 1 from staff_profiles where lower(email)=e and id<>s.id) or exists(select 1 from auth.users u where lower(u.email)=e and u.id is distinct from s.auth_user_id) then raise exception 'DUPLICATE_EMAIL'; end if;
 old:=s.email;
 update staff_profiles set email=e where id=s.id;
 if s.auth_user_id is not null then perform fn_end_sessions(s.auth_user_id); end if;
 insert into platform_email_sync(staff_id,organization_id,initiated_by,old_email) values(s.id,s.organization_id,auth.uid(),old)
   on conflict (staff_id) do update set attempts=0,state='open',closed_at=null,initiated_by=auth.uid(),since=now(),old_email=old;
 perform fn_platform_audit(fn_operator_hotel(),'operator.staff_email_changed',null,jsonb_build_object('staff_id',s.id,'initiated_by',auth.uid()));
 return jsonb_build_object('staff_id',s.id,'auth_user_id',s.auth_user_id,'email',e,'changed',true);
end $$;
revoke all on function fn_platform_staff_email_set(uuid,text) from public,anon;
grant execute on function fn_platform_staff_email_set(uuid,text) to authenticated;

-- What Auth has to be (the truth, read now) and whether it is.
create or replace function fn_platform_staff_email_pending(p_staff uuid) returns jsonb language plpgsql stable security definer set search_path=public as $$
declare s staff_profiles%rowtype; y platform_email_sync%rowtype; a text;
begin
 if fn_operator_hotel() is null then raise exception 'FORBIDDEN: operator hotel scope required' using errcode='42501'; end if;
 select * into s from staff_profiles where id=p_staff and organization_id=fn_operator_hotel() and not is_system;
 if not found then raise exception 'NOT_FOUND'; end if;
 select email into a from auth.users where id=s.auth_user_id;
 select * into y from platform_email_sync where staff_id=s.id;
 return jsonb_build_object('profile_email',s.email,'auth_email',a,'auth_user_id',s.auth_user_id,
   'in_sync',(s.auth_user_id is null or lower(coalesce(a,''))=lower(s.email)),'recorded',found,'initiated_by',y.initiated_by,'since',y.since,
   'repair_scope',case when s.auth_user_id is null or lower(coalesce(a,''))=lower(s.email) then 'none' else 'force_required' end);
end $$;
revoke all on function fn_platform_staff_email_pending(uuid) from public,anon;
grant execute on function fn_platform_staff_email_pending(uuid) to authenticated;

-- Closes the record only when Auth really carries the profile e-mail (compared in the database, now). Otherwise the edge function repeats.
create or replace function fn_platform_staff_email_synced(p_staff uuid) returns jsonb language plpgsql security definer set search_path=public as $$
declare s staff_profiles%rowtype; a text; ok boolean;
begin
 if fn_operator_hotel() is null then raise exception 'FORBIDDEN: operator hotel scope required' using errcode='42501'; end if;
 select * into s from staff_profiles where id=p_staff and organization_id=fn_operator_hotel() and not is_system for update;
 if not found then raise exception 'NOT_FOUND'; end if;
 select email into a from auth.users where id=s.auth_user_id;
 ok:=s.auth_user_id is null or lower(coalesce(a,''))=lower(s.email);
 if ok then update platform_email_sync set state='closed',closed_at=now() where staff_id=s.id and state='open';
 else update platform_email_sync set attempts=attempts+1 where staff_id=s.id; end if;
 return jsonb_build_object('in_sync',ok,'email',s.email,'auth_user_id',s.auth_user_id);
end $$;
revoke all on function fn_platform_staff_email_synced(uuid) from public,anon;
grant execute on function fn_platform_staff_email_synced(uuid) to authenticated;


-- Repair of an Auth mismatch is never inferred. The change request itself moves Auth to the new profile e-mail (and re-checks within
-- the same request); any later mismatch is shown by fn_platform_staff_email_pending and is rewritten only by an operator's explicit
-- forced repair, audited with what Auth had. This keeps a member's own legitimate Auth change (including a revert to an old address)
-- from being overwritten by anything but a deliberate, attributed operator action.
create or replace function fn_platform_staff_email_repair_begin(p_staff uuid,p_force boolean default false) returns jsonb language plpgsql security definer set search_path=public as $$
declare s staff_profiles%rowtype; y platform_email_sync%rowtype; a text; scope text;
begin
 if fn_operator_hotel() is null then raise exception 'FORBIDDEN: operator hotel scope required' using errcode='42501'; end if;
 select * into s from staff_profiles where id=p_staff and organization_id=fn_operator_hotel() and not is_system for update;
 if not found then raise exception 'NOT_FOUND'; end if;
 if s.role='owner' then raise exception 'FORBIDDEN: owner login requires owner-controlled recovery' using errcode='42501'; end if;
 select * into y from platform_email_sync where staff_id=s.id;
 select email into a from auth.users where id=s.auth_user_id;
 scope:='force';
 -- nothing about an Auth mismatch proves who wrote it (address, age and an open record are all forgeable by a legitimate account
 -- action), so a repair outside the request that made the change always needs the operator's explicit force
 if not coalesce(p_force,false) then raise exception 'NOT_OURS'; end if;
 if s.auth_user_id is null or lower(coalesce(a,''))=lower(s.email) then return jsonb_build_object('repair',false,'in_sync',true); end if;
 insert into platform_email_sync(staff_id,organization_id,initiated_by,old_email) values(s.id,s.organization_id,auth.uid(),coalesce(a,''))
   on conflict (staff_id) do update set state='open',closed_at=null,attempts=0;
 perform fn_platform_audit(fn_operator_hotel(),'operator.staff_email_repair',null,jsonb_build_object('staff_id',s.id,'scope',scope,'forced',coalesce(p_force,false),'repaired_by',auth.uid()));
 return jsonb_build_object('repair',true,'scope',scope);
end $$;
revoke all on function fn_platform_staff_email_repair_begin(uuid,boolean) from public,anon;
grant execute on function fn_platform_staff_email_repair_begin(uuid,boolean) to authenticated;

-- A platform operator cannot use owner-shaped staff RPCs to bypass owner login recovery restrictions.
do $guard$ declare d text; a text; begin
 d:=pg_get_functiondef('public.fn_admin_update_staff(jsonb)'::regprocedure);
 a:='  if not found then raise exception ''NOT_FOUND: staff''; end if;';
 if (length(d)-length(replace(d,a,'')))/length(a)<>1 or position('declare sp staff_profiles%rowtype;' in d)=0 then raise exception '0174 staff-update anchor or sp declaration'; end if;
 execute replace(d,a,a||E'\n  if fn_in_operator_context() and (sp.role=''owner'' or coalesce(p->>''role'','''')=''owner'') then raise exception ''FORBIDDEN: operator cannot change an owner'' using errcode=''42501''; end if;');
 d:=pg_get_functiondef('public.fn_admin_staff_invite_target__impl(uuid)'::regprocedure);
 a:=E'begin\n if not fn_has_role(''owner'') then raise exception ''FORBIDDEN'' using errcode=''42501'';end if;';
 if (length(d)-length(replace(d,a,'')))/length(a)<>1 then raise exception '0174 invite-target anchor';end if;
 execute replace(d,a,a||E'\n if fn_in_operator_context() and exists(select 1 from staff_profiles where id=p_staff and organization_id=fn_user_org_id() and role=''owner'') then raise exception ''FORBIDDEN: operator cannot invite owner'' using errcode=''42501'';end if;');
end $guard$;

-- Owner removal/session revocation cannot be used as an indirect account takeover.
do $guard$ declare d text;a text; f text; begin
 foreach f in array array['fn_admin_set_staff_active(uuid,boolean,text)','fn_admin_force_logout(uuid,text)'] loop
  d:=pg_get_functiondef(('public.'||f)::regprocedure);
  a:='  if not found then raise exception ''NOT_FOUND: staff''; end if;';
  if (length(d)-length(replace(d,a,'')))/length(a)<>1 or d not like '%sp staff_profiles%rowtype%' then raise exception '0174 owner route anchor: %',f;end if;
  execute replace(d,a,a||E'\n  if fn_in_operator_context() and sp.role=''owner'' then raise exception ''FORBIDDEN: operator cannot remove or sign out owner'' using errcode=''42501'';end if;');
 end loop;
end $guard$;
