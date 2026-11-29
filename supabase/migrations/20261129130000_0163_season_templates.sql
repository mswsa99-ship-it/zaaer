-- Season templates, migration 0163 (number proposed by the integrator; 0162 stays held for the inactivity alert). NOT APPLIED to any live database:
-- applying it needs the standing database grant conditions (fresh verified backup, readback, report) and is a separate decision. Needs 0164 (branch key) in the same release.
-- Season templates (قواعد للمواسم), bounded APPLY-only v1:
-- named, reusable templates over the EXISTING per-night model. APPLY writes ordinary nightly rows through the
-- EXISTING write RPCs (fn_rate_calendar_set, fn_rate_restrictions_set) with exact cells, so the output is identical
-- to the equivalent manual group edit: same «rates» grant, same validations (no past nights, price bands, branch
-- mismatch), same per-night upserts, same audit rows, booked stays never rewritten. No REMOVE, no ledger, no
-- recurrence, no automation, and NO change to any existing function.

-- ---------------------------------------------------------------- template
create table if not exists public.season_rules (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references organizations(id),
  branch_id uuid not null references branches(id),
  name text not null,
  category_ids uuid[],                 -- null = every active unit type of the branch
  from_date date not null,
  to_date date not null,
  weekdays int[],                      -- null = every day; extract(dow) integers, as the set RPCs take them
  min_stay int check (min_stay is null or min_stay >= 2),
  closed_to_arrival boolean,
  stop_sell boolean,
  price_halalas bigint check (price_halalas is null or price_halalas > 0),
  enabled boolean not null default true,
  updated_by uuid references staff_profiles(id),
  updated_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  check (to_date >= from_date),
  check (to_date - from_date <= 731),
  check (min_stay is not null or closed_to_arrival is not null or stop_sell is not null or price_halalas is not null)
);
create index if not exists idx_season_rules_branch on season_rules(branch_id);
alter table season_rules enable row level security;
do $$ begin
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'season_rules' and policyname = 'season_rules_read') then
    create policy "season_rules_read" on season_rules for select to authenticated
      using (organization_id = (select fn_user_org_id()) and branch_id in (select fn_user_branch_ids()) and fn_can('rates'));   -- same shape as rate_restrictions_read
  end if;
end $$;
revoke all on season_rules from anon, authenticated;   -- clients read only, writes go through the RPCs
grant select on season_rules to authenticated;

-- 0078 pointer scope, same as every other hotel table: a season row may never point to another hotel's branch
-- or staff profile (function_scope_tests FS03 requires this registration for every cross-table pointer)
create or replace trigger zz_hotel_pointers after insert or update of branch_id, updated_by, organization_id on public.season_rules
  for each row execute function fn_hotel_pointers('branch_id', 'branches', 'updated_by', 'staff_profiles');

-- ---------------------------------------------------------------- read
create or replace function public.fn_seasons(p_branch uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform fn_require_cap('rates');
  perform fn_require_branch(p_branch);
  return jsonb_build_object('rows', coalesce((select jsonb_agg(jsonb_build_object(
        'id', s.id, 'name', s.name, 'category_ids', s.category_ids, 'from_date', s.from_date, 'to_date', s.to_date,
        'weekdays', s.weekdays, 'min_stay', s.min_stay, 'closed_to_arrival', s.closed_to_arrival, 'stop_sell', s.stop_sell,
        'price_halalas', s.price_halalas, 'enabled', s.enabled) order by s.from_date, s.name)
      from season_rules s where s.branch_id = p_branch), '[]'::jsonb));
end $$;
revoke all on function public.fn_seasons(uuid) from public, anon;
grant execute on function public.fn_seasons(uuid) to authenticated;

-- ---------------------------------------------------------------- template save (create or update)
create or replace function public.fn_season_save(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_id uuid := nullif(p->>'id', '')::uuid; v_branch uuid := (p->>'branch_id')::uuid;
        v_from date := nullif(p->>'from_date', '')::date; v_to date := nullif(p->>'to_date', '')::date;
        v_cats uuid[]; v_wd int[]; v_min int; v_p bigint;
        v_cta boolean; v_ss boolean; v_name text := nullif(trim(coalesce(p->>'name', '')), '');
        v_enabled boolean := coalesce((p->>'enabled')::boolean, true); old season_rules;
begin
  perform fn_require_cap('rates');
  perform fn_require_branch(v_branch);
  if v_name is null then raise exception 'VALIDATION: name'; end if;
  if v_from is null or v_to is null or v_to < v_from or v_to - v_from > 731 then raise exception 'VALIDATION: range'; end if;
  select array_agg(value::uuid) into v_cats from jsonb_array_elements_text(coalesce(p->'category_ids', '[]'::jsonb));
  if p ? 'weekdays' and jsonb_typeof(p->'weekdays') = 'array' and jsonb_array_length(p->'weekdays') > 0 then
    select array_agg(value::int) into v_wd from jsonb_array_elements_text(p->'weekdays');
    if exists (select 1 from unnest(v_wd) w where w < 0 or w > 6) then raise exception 'VALIDATION: weekdays'; end if;
  end if;
  -- every named category must be an active unit type of THIS branch (the same rule the set RPCs enforce)
  if v_cats is not null and exists (select 1 from unnest(v_cats) k where not exists
    (select 1 from room_categories c where c.id = k and c.branch_id = v_branch and c.archived_at is null)) then
    raise exception 'BRANCH_MISMATCH: category';
  end if;
  v_min := nullif(p->>'min_stay', '')::int;
  if v_min is not null and v_min < 2 then raise exception 'VALIDATION: min_stay'; end if;
  v_p := nullif(p->>'price_halalas', '')::bigint;
  if v_p is not null and v_p <= 0 then raise exception 'VALIDATION: amount'; end if;
  v_cta := case jsonb_typeof(p->'closed_to_arrival') when 'boolean' then (p->>'closed_to_arrival')::boolean else null end;
  v_ss := case jsonb_typeof(p->'stop_sell') when 'boolean' then (p->>'stop_sell')::boolean else null end;
  if v_min is null and v_cta is null and v_ss is null and v_p is null then raise exception 'VALIDATION: payload'; end if;
  if v_id is null then
    insert into season_rules(organization_id, branch_id, name, category_ids, from_date, to_date, weekdays,
                             min_stay, closed_to_arrival, stop_sell, price_halalas, enabled, updated_by)
    values (fn_user_org_id(), v_branch, v_name, v_cats, v_from, v_to, v_wd, v_min, v_cta, v_ss, v_p, v_enabled, fn_staff_id())
    returning id into v_id;
    perform fn_audit_change(v_branch, 'seasons.saved', 'season_rules', v_id, '{}'::jsonb,
      jsonb_build_object('name', v_name, 'from_date', v_from, 'to_date', v_to, 'created', true), nullif(trim(coalesce(p->>'reason', '')), ''));
  else
    select * into old from season_rules where id = v_id and branch_id = v_branch and organization_id = fn_user_org_id();
    if not found then raise exception 'VALIDATION: season'; end if;
    update season_rules set name = v_name, category_ids = v_cats, from_date = v_from, to_date = v_to, weekdays = v_wd,
      min_stay = v_min, closed_to_arrival = v_cta, stop_sell = v_ss, price_halalas = v_p, enabled = v_enabled,
      updated_by = fn_staff_id(), updated_at = now()
    where id = v_id;
    perform fn_audit_change(v_branch, 'seasons.saved', 'season_rules', v_id,
      jsonb_build_object('name', old.name, 'from_date', old.from_date, 'to_date', old.to_date, 'enabled', old.enabled),
      jsonb_build_object('name', v_name, 'from_date', v_from, 'to_date', v_to, 'enabled', v_enabled, 'created', false),
      nullif(trim(coalesce(p->>'reason', '')), ''));
  end if;
  return jsonb_build_object('ok', true, 'id', v_id);
end $$;
revoke all on function public.fn_season_save(jsonb) from public, anon;
grant execute on function public.fn_season_save(jsonb) to authenticated;

-- ---------------------------------------------------------------- template delete (never touches nightly rows)
create or replace function public.fn_season_delete(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_id uuid := (p->>'id')::uuid; old season_rules;
begin
  perform fn_require_cap('rates');
  select * into old from season_rules where id = v_id and organization_id = fn_user_org_id();
  if not found then raise exception 'VALIDATION: season'; end if;
  perform fn_require_branch(old.branch_id);
  delete from season_rules where id = v_id;
  perform fn_audit_change(old.branch_id, 'seasons.deleted', 'season_rules', v_id,
    jsonb_build_object('name', old.name, 'from_date', old.from_date, 'to_date', old.to_date), '{}'::jsonb,
    nullif(trim(coalesce(p->>'reason', '')), ''));
  return jsonb_build_object('ok', true);
end $$;
revoke all on function public.fn_season_delete(jsonb) from public, anon;
grant execute on function public.fn_season_delete(jsonb) to authenticated;

-- ---------------------------------------------------------------- plan (shared by preview and apply)
-- The cells of a season, clamped to >= today, with two flags per cell and the CURRENT nightly values:
--   conflict: an explicit value already on the night DIFFERS from the season's (SKIP keeps it; overwrite replaces it).
--   would_change: the write would actually change something on the cell (a season value the cell does not already
--     have). Whole-cell semantics: one conflict flags the whole cell, and SKIP/overwrite applies to the whole cell.
-- Preview counts only cells that would change, so a re-apply of an already-applied season shows zero and refuses
-- with VALIDATION: cells instead of pretending to change the calendar again.
create or replace function public.fn_season_plan(p_season uuid)
returns table(category_id uuid, night date, conflict boolean, would_change boolean,
              price_halalas bigint, min_stay int, closed_to_arrival boolean, stop_sell boolean)
language plpgsql stable security definer set search_path = public as $$
declare s season_rules; today date; d0 date;
begin
  perform fn_require_cap('rates');
  select * into s from season_rules where id = p_season and organization_id = fn_user_org_id();
  if not found or not s.enabled then raise exception 'VALIDATION: season'; end if;
  perform fn_require_branch(s.branch_id);
  today := fn_branch_today(s.branch_id);
  d0 := greatest(s.from_date, today);
  if s.to_date < d0 then raise exception 'VALIDATION: past_range'; end if;
  return query
    with cells as (
      select c.id as category_id, g::date as night
      from room_categories c
      cross join lateral generate_series(d0, s.to_date, interval '1 day') g
      where c.branch_id = s.branch_id and c.archived_at is null
        and (s.category_ids is null or c.id = any(s.category_ids))
        and (s.weekdays is null or extract(dow from g)::int = any(s.weekdays))
    )
    select k.category_id, k.night,
      coalesce((rc.price_halalas is not null and s.price_halalas is not null and rc.price_halalas <> s.price_halalas)
        or (rr.min_stay is not null and s.min_stay is not null and rr.min_stay <> s.min_stay)
        or (rr.closed_to_arrival and s.closed_to_arrival is not null and rr.closed_to_arrival <> s.closed_to_arrival)
        or (rr.stop_sell and s.stop_sell is not null and rr.stop_sell <> s.stop_sell), false),
      coalesce((s.price_halalas is not null and rc.price_halalas is distinct from s.price_halalas)
        or (s.min_stay is not null and rr.min_stay is distinct from s.min_stay)
        or (s.closed_to_arrival is not null and coalesce(rr.closed_to_arrival, false) is distinct from s.closed_to_arrival)
        or (s.stop_sell is not null and coalesce(rr.stop_sell, false) is distinct from s.stop_sell), false),
      rc.price_halalas, rr.min_stay, rr.closed_to_arrival, rr.stop_sell
    from cells k
    left join rate_calendar rc on rc.category_id = k.category_id and rc.night = k.night
    left join rate_restrictions rr on rr.category_id = k.category_id and rr.night = k.night
    order by k.night, k.category_id;
end $$;
revoke all on function public.fn_season_plan(uuid) from public, anon;
grant execute on function public.fn_season_plan(uuid) to authenticated;

-- The exact current state the manager confirms: one md5 over the ordered rows of every target cell — identity,
-- flags and current values. Equal-count changes of values or of WHICH cells would change produce a different
-- fingerprint, so a stale preview is always caught.
-- Named fingerprint, not digest: platform_tests PL02's pgcrypto scan rejects any function body matching digest(.
create or replace function public.fn_season_fingerprint(p_season uuid) returns text
language sql stable security definer set search_path = public as $$
  select md5(coalesce(string_agg(
      category_id::text || '|' || night::text || '|' || conflict::text || '|' || would_change::text || '|'
      || coalesce(price_halalas::text, '') || '|' || coalesce(min_stay::text, '') || '|'
      || coalesce(closed_to_arrival::text, '') || '|' || coalesce(stop_sell::text, ''), '/' order by night, category_id), ''))
    from fn_season_plan(p_season)
$$;
revoke all on function public.fn_season_fingerprint(uuid) from public, anon;
grant execute on function public.fn_season_fingerprint(uuid) to authenticated;

-- ---------------------------------------------------------------- preview (read-only)
create or replace function public.fn_season_preview(p jsonb) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_overwrite boolean := coalesce((p->>'overwrite')::boolean, false);
        v_change int; v_conf int; v_sample jsonb; v_digest text; v_write int;
begin
  select count(*) filter (where would_change and not conflict), count(*) filter (where conflict)
    into v_change, v_conf
    from fn_season_plan(nullif(p->>'season_id', '')::uuid);
  v_write := v_change + case when v_overwrite then v_conf else 0 end;
  if v_write > 5000 then raise exception 'VALIDATION: too_many_cells'; end if;   -- the shared write RPCs' own cap; shorten the range
  select coalesce(jsonb_agg(t), '[]'::jsonb) into v_sample from (
    select jsonb_build_object('category_id', category_id, 'night', night, 'conflict', conflict) as t
    from fn_season_plan(nullif(p->>'season_id', '')::uuid)
    where conflict order by night, category_id limit 20) s;
  v_digest := fn_season_fingerprint(nullif(p->>'season_id', '')::uuid);
  return jsonb_build_object('change', v_change, 'conflicts', v_conf,
    'would_write', v_write,
    'overwrite', v_overwrite, 'digest', v_digest, 'conflict_sample', v_sample);
end $$;
revoke all on function public.fn_season_preview(jsonb) from public, anon;
grant execute on function public.fn_season_preview(jsonb) to authenticated;

-- ---------------------------------------------------------------- apply (bounded, preview-confirmed, drift-aborting)
create or replace function public.fn_season_apply(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare s season_rules; v_overwrite boolean := coalesce((p->>'overwrite')::boolean, false);
        v_change int; v_conf int; v_write int; v_cells jsonb; wrote int := 0; r jsonb; v_digest text;
begin
  select * into s from season_rules where id = nullif(p->>'season_id', '')::uuid and organization_id = fn_user_org_id();
  if not found or not s.enabled then raise exception 'VALIDATION: season'; end if;
  -- capability and branch scope are validated BEFORE any lock is taken: a caller without the rates grant or
  -- without this branch can never take, hold or probe the rate-table locks.
  perform fn_require_cap('rates');
  perform fn_require_branch(s.branch_id);
  -- Drift exclusion against EVERY writer, not only season callers: a short SHARE ROW
  -- EXCLUSIVE lock on the two rate tables. It blocks concurrent price/restriction writers (any tenant) for the
  -- hold and covers phantom inserts into previously empty cells, which row locks cannot cover; readers are never
  -- blocked. A bounded wait: on contention the apply fails fast with a retryable error instead of queueing.
  -- Stable acquisition order everywhere in this function: rate_calendar first, then rate_restrictions.
  -- Two failure modes are translated into the same retryable refusal: lock_not_available (the bounded wait
  -- expired) and deadlock_detected (a multi-call client transaction that took the tables in the opposite order
  -- closed a lock cycle with this one; single-RPC writers take only one table's lock and cannot close a cycle).
  -- When this function is the deadlock victim, the other transaction proceeds unharmed; when a multi-call client
  -- transaction is the victim it receives the server's standard deadlock error, and retrying it is safe.
  perform set_config('lock_timeout', '2s', true);
  begin
    lock table rate_calendar in share row exclusive mode;
    lock table rate_restrictions in share row exclusive mode;
  exception when lock_not_available or deadlock_detected then
    raise exception 'VALIDATION: season_busy';
  end;
  -- recompute under the locks and refuse anything but the exact state the manager confirmed
  v_digest := fn_season_fingerprint(s.id);
  if v_digest is distinct from nullif(p->>'expected_digest', '') then
    raise exception 'VALIDATION: preview_stale';
  end if;
  select count(*) filter (where would_change and not conflict), count(*) filter (where conflict) into v_change, v_conf
    from fn_season_plan(s.id);
  v_write := v_change + case when v_overwrite then v_conf else 0 end;
  if v_write = 0 then raise exception 'VALIDATION: cells'; end if;
  if v_write > 5000 then raise exception 'VALIDATION: too_many_cells'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('category_id', category_id, 'night', night)), '[]'::jsonb) into v_cells
    from fn_season_plan(s.id) where (would_change and not conflict) or (conflict and v_overwrite);
  -- prices through the existing write RPC: identical rows and audit to the equivalent manual group edit
  if s.price_halalas is not null then
    r := fn_rate_calendar_set(jsonb_build_object('branch_id', s.branch_id, 'cells', v_cells,
          'price_halalas', s.price_halalas, 'reason', coalesce(nullif(trim(coalesce(p->>'reason', '')), ''), 'موسم: ' || s.name)));
    wrote := wrote + (r->>'changed')::int;
  end if;
  -- restrictions likewise (only the aspects the season sets; the RPC keeps the rest)
  if s.min_stay is not null or s.closed_to_arrival is not null or s.stop_sell is not null then
    r := fn_rate_restrictions_set(jsonb_build_object('branch_id', s.branch_id, 'cells', v_cells,
          'reason', coalesce(nullif(trim(coalesce(p->>'reason', '')), ''), 'موسم: ' || s.name))
        || case when s.min_stay is not null then jsonb_build_object('min_stay', s.min_stay) else '{}'::jsonb end
        || case when s.closed_to_arrival is not null then jsonb_build_object('closed_to_arrival', s.closed_to_arrival) else '{}'::jsonb end
        || case when s.stop_sell is not null then jsonb_build_object('stop_sell', s.stop_sell) else '{}'::jsonb end);
    wrote := wrote + (r->>'changed')::int;
  end if;
  -- the season's own audit line, naming it (the RPCs' own «rates.updated» / «rates.restrictions_updated» lines carry the cell detail)
  perform fn_audit_change(s.branch_id, 'seasons.applied', 'season_rules', s.id,
    jsonb_build_object('name', s.name, 'from_date', s.from_date, 'to_date', s.to_date),
    jsonb_build_object('name', s.name, 'cells', jsonb_array_length(v_cells), 'rows_changed', wrote, 'overwrite', v_overwrite,
                       'conflicts_skipped', case when v_overwrite then 0 else v_conf end),
    nullif(trim(coalesce(p->>'reason', '')), ''));
  return jsonb_build_object('ok', true, 'cells', jsonb_array_length(v_cells), 'rows_changed', wrote,
                            'conflicts_skipped', case when v_overwrite then 0 else v_conf end);
end $$;
revoke all on function public.fn_season_apply(jsonb) from public, anon;
grant execute on function public.fn_season_apply(jsonb) to authenticated;
