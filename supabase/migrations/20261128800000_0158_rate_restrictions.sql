-- 0158 (LOCAL CANDIDATE, NOT APPLIED, NOT RUN, NOT REVIEWED): stay restrictions, tranche 1.
-- Min stay, closed to arrival, stop sell, keyed by unit type and night. Base ec63279 (0157 applied).
-- Policy 1, user yes 2026-11-28 20:02:32 (reply to the 19:58:59 question): owner or manager may override a restriction on a booking
--   with a recorded reason (3 to 500 chars); every other role is bound. Contract amendment 1 rules apply.
-- Policy 2, user yes 2026-11-28 20:04:04 (reply to the 20:02:38 question): a booking confirmed on an external channel that breaks a
--   restriction is recorded with a review item instead of refused. Contract amendment 2 rules apply. Provenance is STAFF-ATTESTED
--   (an external source of the caller's hotel plus the platform number the staff member typed), not verified against the platform.
-- No existing function changes its arguments or return keys; changed bodies are the ec63279 effective definitions with only marked additions.

create table if not exists rate_restrictions (
  id uuid primary key default gen_random_uuid(),
  organization_id uuid not null references organizations(id),
  branch_id uuid not null references branches(id),
  category_id uuid not null references room_categories(id),
  night date not null,
  min_stay int check (min_stay is null or min_stay >= 2),
  closed_to_arrival boolean not null default false,
  stop_sell boolean not null default false,
  updated_by uuid references staff_profiles(id),
  updated_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  unique (category_id, night)
);
create index if not exists idx_rate_restrictions_branch_night on rate_restrictions(branch_id, night);
alter table rate_restrictions enable row level security;
do $$ begin
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'rate_restrictions' and policyname = 'rate_restrictions_read') then
    create policy "rate_restrictions_read" on rate_restrictions for select to authenticated
      using (organization_id = (select fn_user_org_id()) and branch_id in (select fn_user_branch_ids()) and fn_can('rates'));   -- same shape as rates_read after 0077
  end if;
end $$;
revoke insert, update, delete on rate_restrictions from anon, authenticated;
revoke all on rate_restrictions from anon, authenticated;   -- default privileges grant every table privilege (including TRUNCATE, TRIGGER, REFERENCES and, on Postgres 17, MAINTAIN); clients read only, writes go through the RPCs
grant select on rate_restrictions to authenticated;
-- hotel pointers (0078): organization, branch, category and staff pointers must belong to one hotel, as for rate_calendar
create or replace trigger zz_hotel_pointers after insert or update of branch_id, category_id, updated_by, organization_id on public.rate_restrictions
  for each row execute function fn_hotel_pointers('branch_id', 'branches', 'category_id', 'room_categories', 'updated_by', 'staff_profiles');

-- ---------------------------------------------------------------- policy constant and the one provenance function
-- 'record_and_review' = user's 20:04:04 yes. 'block' = refuse external bookings like direct ones.
create or replace function fn_restriction_external_mode() returns text language sql immutable set search_path = public as $$ select 'record_and_review'::text $$;
revoke all on function fn_restriction_external_mode() from public, anon, authenticated;

-- What happens to a stay that breaks a restriction, decided only from rows the server holds: the source must be an active
-- external source of the caller's hotel and a platform number must be given. Staff-attested: it proves the staff member named
-- the platform and its number, not that the platform confirmed. When channel sync exists, upgrade THIS function only.
create or replace function fn_stay_restriction_mode(p_source uuid, p_ext_ref text, p_org uuid) returns text
language sql stable security definer set search_path = public as $$
  select case when fn_restriction_external_mode() = 'record_and_review' and nullif(btrim(coalesce(p_ext_ref, '')), '') is not null
              and exists (select 1 from booking_sources s where s.id = p_source and s.organization_id = p_org and s.is_active and s.kind::text = 'external')
         then 'record_and_review' else 'block' end;
$$;
revoke all on function fn_stay_restriction_mode(uuid, text, uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------- the check (read only, never raises for a rule)
-- Past nights are never restricted (a late entry or an old stay is not a sale of that night).
-- the rule check WITHOUT a caller guard: internal, used by paths whose caller is already authorised (staff entry points, and the guest journey, where no staff identity exists)
create or replace function fn_stay_restrictions_raw(p_branch uuid, p_category uuid, p_check_in date, p_check_out date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_today date; v_n int; v_out jsonb;
begin
  if p_check_in is null or p_check_out is null or p_check_out <= p_check_in or p_check_out - p_check_in > 366 then raise exception 'VALIDATION: dates'; end if;
  if not exists (select 1 from room_categories where id = p_category and branch_id = p_branch) then raise exception 'BRANCH_MISMATCH: category'; end if;
  v_today := fn_branch_today(p_branch);
  v_n := p_check_out - p_check_in;
  select coalesce(jsonb_agg(s.v order by s.ord, s.night), '[]'::jsonb) into v_out from (
    select 1 as ord, r.night, jsonb_build_object('rule', 'closed_to_arrival', 'night', r.night) as v
      from rate_restrictions r where r.category_id = p_category and r.night = p_check_in and r.closed_to_arrival and r.night >= v_today
    union all
    select 2, r.night, jsonb_build_object('rule', 'min_stay', 'night', r.night, 'min_stay', r.min_stay, 'nights', v_n)
      from rate_restrictions r where r.category_id = p_category and r.night = p_check_in and r.min_stay is not null and v_n < r.min_stay and r.night >= v_today
    union all
    select 3, r.night, jsonb_build_object('rule', 'stop_sell', 'night', r.night)
      from rate_restrictions r where r.category_id = p_category and r.night >= p_check_in and r.night < p_check_out and r.stop_sell and r.night >= v_today
  ) s;
  return v_out;
end $$;
revoke all on function fn_stay_restrictions_raw(uuid, uuid, date, date) from public, anon, authenticated;

create or replace function fn_check_stay_restrictions(p_branch uuid, p_category uuid, p_check_in date, p_check_out date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform fn_require_branch(p_branch);
  return fn_stay_restrictions_raw(p_branch, p_category, p_check_in, p_check_out);
end $$;
revoke all on function fn_check_stay_restrictions(uuid, uuid, date, date) from public, anon, authenticated;

-- ---------------------------------------------------------------- the enforcement (internal, writes nothing)
-- p_mode: 'full' (new stay: all three rules), 'extend' (added nights: stop sell only), 'switch' (remaining nights on the new type: stop sell only).
-- p_ext_mode: result of fn_stay_restriction_mode for the stay's source. Returns {disposition: ok | override | review, violations}
-- or raises VALIDATION: restriction_*.
--  override: owner/manager (checked here, in the caller's session) with a reason of 3 to 500 chars after trimming.
--  review:   p_ext_mode = 'record_and_review' and mode full or extend (a switch is never external-recorded).
-- The caller writes the audit row or review item after the reservation exists.
create or replace function fn_enforce_stay_restrictions(p_branch uuid, p_category uuid, p_from date, p_to date, p_ext_mode text,
                                                        p_override_reason text, p_mode text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v jsonb; x jsonb; v_reason text := nullif(btrim(coalesce(p_override_reason, '')), '');
begin
  v := fn_stay_restrictions_raw(p_branch, p_category, p_from, p_to);   -- no caller guard here: staff callers are guarded by their entry point, the guest journey has no staff identity
  if p_mode in ('extend', 'switch') then
    select coalesce(jsonb_agg(e), '[]'::jsonb) into v from jsonb_array_elements(v) e where e->>'rule' = 'stop_sell';
  end if;
  if jsonb_array_length(v) = 0 then return jsonb_build_object('disposition', 'ok', 'violations', v); end if;
  if v_reason is not null and char_length(v_reason) between 3 and 500 and fn_has_role('owner', 'manager') then
    return jsonb_build_object('disposition', 'override', 'violations', v);
  end if;
  if p_mode in ('full', 'extend') and p_ext_mode = 'record_and_review' then
    return jsonb_build_object('disposition', 'review', 'violations', v);
  end if;
  x := v->0;
  raise exception 'VALIDATION: restriction_% (night %, min %)',
    case x->>'rule' when 'closed_to_arrival' then 'closed_arrival' else x->>'rule' end, x->>'night', coalesce(x->>'min_stay', '-');
end $$;
revoke all on function fn_enforce_stay_restrictions(uuid, uuid, date, date, text, text, text) from public, anon, authenticated;

-- writes what an enforcement result asks for, once the reservation exists (same transaction as the booking or amendment)
create or replace function fn_record_stay_restriction(p_reservation uuid, p_branch uuid, p_disp jsonb, p_reason text, p_mode text, p_source_code text, p_ext_ref text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_disp->>'disposition' = 'override' then
    perform fn_audit_change(p_branch, 'reservation.restriction_override', 'reservation', p_reservation, null,
      jsonb_build_object('mode', p_mode, 'violations', p_disp->'violations'), btrim(p_reason));
  elsif p_disp->>'disposition' = 'review' then
    perform fn_audit_change(p_branch, 'reservation.restriction_recorded', 'reservation', p_reservation, null,
      jsonb_build_object('mode', p_mode, 'violations', p_disp->'violations', 'source', p_source_code, 'external_ref', p_ext_ref), null);
    perform fn_add_review_item(p_branch, 'stay_restriction_conflict', 'reservation', p_reservation, p_reservation,
      'حجز من منصة خارجية يخالف قيود الإقامة', null,
      jsonb_build_object('mode', p_mode, 'violations', p_disp->'violations', 'source', p_source_code, 'external_ref', p_ext_ref));
  end if;
end $$;
revoke all on function fn_record_stay_restriction(uuid, uuid, jsonb, text, text, text, text) from public, anon, authenticated;

-- ---------------------------------------------------------------- read
create or replace function fn_rate_restrictions(p_branch uuid, p_from date, p_to date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  perform fn_require_cap('rates');
  perform fn_require_branch(p_branch);
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 92 then raise exception 'VALIDATION: range'; end if;
  return jsonb_build_object('rows', coalesce((select jsonb_agg(jsonb_build_object('category_id', r.category_id, 'night', r.night, 'min_stay', r.min_stay,
            'closed_to_arrival', r.closed_to_arrival, 'stop_sell', r.stop_sell) order by r.night, r.category_id)
         from rate_restrictions r where r.branch_id = p_branch and r.night between p_from and p_to), '[]'::jsonb));
end $$;
revoke all on function fn_rate_restrictions(uuid, date, date) from public, anon;
grant execute on function fn_rate_restrictions(uuid, date, date) to authenticated;

-- ---------------------------------------------------------------- write
create or replace function fn_rate_restrictions_set(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_branch uuid := (p->>'branch_id')::uuid; today date; cats uuid[]; wd int[]; d0 date := nullif(p->>'from', '')::date; d1 date := nullif(p->>'to', '')::date;
        v_cells jsonb := p->'cells'; v_clear boolean := coalesce(p->>'clear', '') = 'true';
        set_min boolean := false; v_min int; clr_min boolean := coalesce(p->>'clear_min_stay', '') = 'true';
        set_c boolean := false; v_c boolean; set_s boolean := false; v_s boolean;
        x record; o_min int; o_c boolean; o_s boolean; has_old boolean; n_min int; n_c boolean; n_s boolean; n int := 0; seen int := 0; before jsonb := '[]'::jsonb; need uuid[];
begin
  perform fn_require_cap('rates');
  perform fn_require_branch(v_branch);
  today := fn_branch_today(v_branch);
  if p ? 'min_stay' and jsonb_typeof(p->'min_stay') = 'number' then
    v_min := (p->>'min_stay')::int;
    if v_min < 2 then raise exception 'VALIDATION: min_stay'; end if;
    set_min := true;
  elsif p ? 'min_stay' and jsonb_typeof(p->'min_stay') <> 'null' then raise exception 'VALIDATION: min_stay'; end if;
  if set_min and clr_min then raise exception 'VALIDATION: min_stay'; end if;
  if p ? 'closed_to_arrival' then
    if jsonb_typeof(p->'closed_to_arrival') <> 'boolean' then raise exception 'VALIDATION: restriction'; end if;
    v_c := (p->>'closed_to_arrival')::boolean; set_c := true;
  end if;
  if p ? 'stop_sell' then
    if jsonb_typeof(p->'stop_sell') <> 'boolean' then raise exception 'VALIDATION: restriction'; end if;
    v_s := (p->>'stop_sell')::boolean; set_s := true;
  end if;
  if not v_clear and not set_min and not clr_min and not set_c and not set_s then raise exception 'VALIDATION: restriction'; end if;
  if v_cells is not null and jsonb_typeof(v_cells) <> 'array' then raise exception 'VALIDATION: cells'; end if;
  if v_cells is null then
    if d0 is null or d1 is null or d1 < d0 or d1 - d0 > 731 then raise exception 'VALIDATION: range'; end if;
    select array_agg(value::uuid) into cats from jsonb_array_elements_text(coalesce(p->'category_ids', '[]'::jsonb));
    if cats is null then raise exception 'VALIDATION: categories'; end if;
    if p ? 'weekdays' and jsonb_typeof(p->'weekdays') = 'array' and jsonb_array_length(p->'weekdays') > 0 then
      select array_agg(value::int) into wd from jsonb_array_elements_text(p->'weekdays');
    end if;
    need := cats;
  else
    select array_agg(distinct (e->>'category_id')::uuid) into need from jsonb_array_elements(v_cells) e;
  end if;
  -- every named category must be an active unit type of THIS branch (no silent skipping of a foreign one)
  if need is not null and exists (select 1 from unnest(need) k where not exists (select 1 from room_categories c where c.id = k and c.branch_id = v_branch and c.archived_at is null)) then
    raise exception 'BRANCH_MISMATCH: category';
  end if;
  for x in
    select c.id as category_id, t.night
    from room_categories c
    join lateral (
      select (e->>'night')::date as night from jsonb_array_elements(coalesce(v_cells, '[]'::jsonb)) e
      where v_cells is not null and (e->>'category_id')::uuid = c.id
      union
      select g::date from generate_series(d0, d1, interval '1 day') g
      where v_cells is null and c.id = any(cats) and (wd is null or extract(dow from g)::int = any(wd))
    ) t on true
    where c.branch_id = v_branch and c.archived_at is null
    order by t.night, c.id
  loop
    seen := seen + 1;
    if seen > 5000 then raise exception 'VALIDATION: too_many_cells'; end if;
    if x.night < today then raise exception 'VALIDATION: past_night'; end if;
    select min_stay, closed_to_arrival, stop_sell into o_min, o_c, o_s from rate_restrictions where category_id = x.category_id and night = x.night;
    has_old := found;
    if not has_old then o_min := null; o_c := false; o_s := false; end if;
    n_min := case when v_clear or clr_min then null when set_min then v_min else o_min end;
    n_c := case when v_clear then false when set_c then v_c else o_c end;
    n_s := case when v_clear then false when set_s then v_s else o_s end;
    if n_min is distinct from o_min or n_c is distinct from o_c or n_s is distinct from o_s then
      if n_min is null and not n_c and not n_s then
        delete from rate_restrictions where category_id = x.category_id and night = x.night;
      else
        insert into rate_restrictions(organization_id, branch_id, category_id, night, min_stay, closed_to_arrival, stop_sell, updated_by)
        values (fn_user_org_id(), v_branch, x.category_id, x.night, n_min, n_c, n_s, fn_staff_id())
        on conflict (category_id, night) do update set min_stay = excluded.min_stay, closed_to_arrival = excluded.closed_to_arrival,
          stop_sell = excluded.stop_sell, updated_by = excluded.updated_by, updated_at = now();
      end if;
      n := n + 1;
      if n <= 400 then
        before := before || jsonb_build_array(jsonb_build_object('category_id', x.category_id, 'night', x.night,
                   'min_stay', o_min, 'closed_to_arrival', o_c, 'stop_sell', o_s));
      end if;
    end if;
  end loop;
  if seen = 0 then raise exception 'VALIDATION: cells'; end if;
  if n > 0 then
    perform fn_audit_change(v_branch, 'rates.restrictions_updated', 'rate_restrictions', v_branch,
      jsonb_build_object('cells', before, 'more', greatest(n - 400, 0)),
      jsonb_build_object('changed', n, 'min_stay', case when v_clear or clr_min then null else v_min end, 'closed_to_arrival', case when v_clear then false else v_c end,
                         'stop_sell', case when v_clear then false else v_s end, 'clear', v_clear, 'from', d0, 'to', d1, 'category_ids', to_jsonb(cats), 'weekdays', to_jsonb(wd), 'cells', v_cells is not null),
      nullif(trim(coalesce(p->>'reason', '')), ''));
  end if;
  return jsonb_build_object('ok', true, 'changed', n, 'matched', seen);
end $$;
revoke all on function fn_rate_restrictions_set(jsonb) from public, anon;
grant execute on function fn_rate_restrictions_set(jsonb) to authenticated;

-- ---------------------------------------------------------------- the stay's restrictions in the quote (new keys only)
CREATE OR REPLACE FUNCTION public.fn_quote_stay(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_branch uuid := (p->>'branch_id')::uuid; v_cat uuid := (p->>'category_id')::uuid; ci date := (p->>'check_in')::date; co date := (p->>'check_out')::date;
        c room_categories%rowtype; b branches%rowtype; src booking_sources%rowtype; platform boolean := false;
        ovr bigint := nullif(p->>'nightly_rate_halalas', '')::bigint; disc bigint := coalesce(nullif(p->>'discount_halalas', '')::bigint, 0);
        runs jsonb; x jsonb; n int; rent_gross bigint := 0; rent_net bigint := 0; tax bigint := 0; net bigint; t bigint; disc_net bigint := 0; disc_tax bigint := 0;
        computed bigint; min_total bigint; sup_max bigint; my_max bigint;
begin
  perform fn_require_branch(v_branch);
  if ci is null or co is null or co <= ci then raise exception 'VALIDATION: dates'; end if;
  if co - ci > 366 then raise exception 'VALIDATION: dates'; end if;
  select * into c from room_categories where id = v_cat and branch_id = v_branch;
  if not found then raise exception 'BRANCH_MISMATCH: category'; end if;
  select * into b from branches where id = v_branch;
  if nullif(p->>'source_id', '') is not null then
    select * into src from booking_sources where id = (p->>'source_id')::uuid and organization_id = fn_user_org_id();
    platform := found and src.kind <> 'direct';
  end if;
  if disc < 0 then raise exception 'VALIDATION: amount'; end if;
  n := co - ci;
  runs := fn_stay_runs(v_cat, ci, co, platform, ovr, coalesce((p->>'periods')::boolean, true));
  for x in select * from jsonb_array_elements(runs) loop
    rent_gross := rent_gross + (x->>'nights')::bigint * (x->>'price')::bigint;
    select * into net, t from fn_apply_tax(v_branch, (x->>'nights')::bigint * (x->>'price')::bigint, true);
    rent_net := rent_net + net; tax := tax + t;
  end loop;
  if disc > rent_gross then raise exception 'VALIDATION: discount_exceeds_rent'; end if;
  if disc > 0 then select * into disc_net, disc_tax from fn_apply_tax(v_branch, -disc, true); end if;
  computed := (select coalesce(sum(s.price_halalas), 0) from fn_stay_prices(v_cat, ci, co, platform, null, true) s);
  min_total := c.min_nightly_halalas * n;
  sup_max := greatest(0, least(floor(rent_gross::numeric * b.supervisor_max_discount_bp / 10000)::bigint, rent_gross - coalesce(min_total, 0)));
  my_max := case when fn_can('disc.after') then rent_gross when fn_can('disc.before') then sup_max else 0 end;
  return jsonb_build_object('nights', n, 'runs', runs, 'channel', case when platform then 'platform' else 'system' end,
    'basis', case when ovr is not null then 'manual' when not coalesce((p->>'periods')::boolean, true) then 'daily' when n >= 30 and c.monthly_price_halalas is not null then 'monthly'
                  when n >= 7 and c.weekly_price_halalas is not null then 'weekly' else 'daily' end,
    'nightly_rate', round(rent_gross::numeric / n)::bigint, 'rent_gross', rent_gross, 'computed_rent', computed,
    'rent', rent_net, 'discount', disc_net, 'tax', tax + disc_tax, 'total', rent_net + disc_net + tax + disc_tax,
    'tax_rate_bp', b.tax_rate_bp, 'prices_include_tax', b.prices_include_tax,
    'min_nightly', c.min_nightly_halalas, 'discount_max', my_max, 'supervisor_discount_max', sup_max,
    'supervisor_max_discount_bp', b.supervisor_max_discount_bp,
    -- 0158: new keys only
    'restrictions', fn_check_stay_restrictions(v_branch, v_cat, ci, co), 'can_override', fn_has_role('owner', 'manager'),
    'restriction_mode', fn_stay_restriction_mode(nullif(p->>'source_id', '')::uuid, coalesce(nullif(btrim(p->>'external_ref'), ''), '(preview)'), fn_user_org_id()));
end $function$
;

-- ---------------------------------------------------------------- booking entry point (same signature, new body)
CREATE OR REPLACE FUNCTION public.fn_staff_create_reservation_unit(p jsonb, p_group_ref text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_branch uuid := (p->>'branch_id')::uuid; v_cat uuid := (p->>'category_id')::uuid; v_room uuid := (p->>'room_id')::uuid;
        ci date := (p->>'check_in')::date; co date := (p->>'check_out')::date; src booking_sources%rowtype; q jsonb; r reservations%rowtype; b branches%rowtype;
        gp guest_profiles%rowtype; v_phone text := nullif(trim(p->>'guest_phone'),''); v_name text := trim(p->>'guest_name'); v_status reservation_status; ext text := nullif(trim(p->>'external_ref'),'');
        v_adults int := coalesce((p->>'adults')::int, 1); v_comp int := coalesce((p->>'companions')::int, 0); cap int;
        v_details jsonb := coalesce(p->'companions_details', '[]'::jsonb); d jsonb; v_arr time; v_dep time;
        v_disc bigint := coalesce(nullif(p->>'discount_halalas', '')::bigint, 0); v_ovr bigint := nullif(p->>'nightly_rate_halalas', '')::bigint;
        v_profile uuid := nullif(p->>'guest_profile_id', '')::uuid; v_new_profile boolean := coalesce((p->>'new_profile')::boolean, false);
        v_collects boolean; v_booked date; platform boolean; f jsonb; vch jsonb; v_con text; v_rdisp jsonb; v_rreason text;  -- 0158
begin
  perform fn_require_cap('res.create');
  perform fn_require_branch(v_branch);
  select * into b from branches where id = v_branch;
  -- 0158: no client key may switch the restriction check off; an override reason from a role without override rights is refused, never ignored
  if p ? 'external_confirmed' or p ? 'skip_restrictions' then raise exception 'VALIDATION: restriction_key'; end if;
  if p ? 'restriction_override_reason' and jsonb_typeof(p->'restriction_override_reason') <> 'null' and not fn_has_role('owner', 'manager') then
    raise exception 'FORBIDDEN: restriction_override' using errcode = '42501';
  end if;
  v_rreason := nullif(btrim(coalesce(p->>'restriction_override_reason', '')), '');
  if ci is null or co is null or co <= ci then raise exception 'VALIDATION: dates'; end if;
  if coalesce(v_name,'') = '' then raise exception 'VALIDATION: guest_name'; end if;
  perform fn_check_person_name(v_name);                                     -- 0047: letters only
  v_phone := fn_check_phone(v_phone, v_profile is null);                   -- 0047: required and well formed (a chosen profile lends its own)
  if jsonb_typeof(v_details) <> 'array' then raise exception 'VALIDATION: companions_details'; end if;
  -- companions: the detailed list wins over a bare count (never fewer rows than people declared)
  if jsonb_array_length(v_details) > v_comp then v_comp := jsonb_array_length(v_details); end if;
  if v_adults < 1 or v_comp < 0 then raise exception 'VALIDATION: guests'; end if;
  for d in select * from jsonb_array_elements(v_details) loop
    if coalesce(trim(d->>'full_name'),'') = '' then raise exception 'VALIDATION: companion_name'; end if;
    perform fn_check_person_name(trim(d->>'full_name'));
    perform fn_check_phone(nullif(trim(d->>'phone'),''), false);
  end loop;
  begin
    v_arr := coalesce(nullif(p->>'arrival_time','')::time, b.check_in_time);
    v_dep := coalesce(nullif(p->>'departure_time','')::time, b.check_out_time);
  exception when others then raise exception 'VALIDATION: times'; end;
  select * into src from booking_sources where id = (p->>'source_id')::uuid and organization_id = fn_user_org_id() and is_active;
  if not found then raise exception 'VALIDATION: source'; end if;
  if src.external_reference_required and ext is null then raise exception 'VALIDATION: external_ref_required'; end if;
  -- decision 4: a platform's booking says who collects and when it was booked there
  platform := src.kind = 'external';
  if platform then
    if (p->>'platform_collects') is null then raise exception 'VALIDATION: platform_collects'; end if;
    v_collects := (p->>'platform_collects')::boolean;
    begin v_booked := nullif(p->>'platform_booked_on', '')::date; exception when others then raise exception 'VALIDATION: platform_booked_on'; end;
    if v_booked is null or v_booked > fn_branch_today(v_branch) or v_booked < ci - 730 then raise exception 'VALIDATION: platform_booked_on'; end if;
  end if;
  -- decision 69: one platform number per booking or group (the units of a group share it)
  if ext is not null and exists (select 1 from reservations x where x.organization_id = fn_user_org_id() and x.source_id = src.id and x.external_ref = ext
                                   and coalesce(x.group_ref, x.id::text) <> coalesce(p_group_ref, '-')) then
    raise exception 'DUPLICATE_EXTERNAL_REF';
  end if;
  select max_capacity into cap from room_categories where id = v_cat and branch_id = v_branch and archived_at is null;
  if cap is null then raise exception 'BRANCH_MISMATCH: category'; end if;
  if v_adults + v_comp > cap then raise exception 'CAPACITY_EXCEEDED'; end if;
  -- 0158: stay restrictions (min stay, closed to arrival, stop sell); the result is written below once the reservation exists
  v_rdisp := fn_enforce_stay_restrictions(v_branch, v_cat, ci, co, fn_stay_restriction_mode(src.id, ext, fn_user_org_id()), v_rreason, 'full');

  -- the stay's nights from the calendar (or the weekly / monthly price), the platform row for a platform booking
  q := fn_quote_stay(jsonb_build_object('branch_id', v_branch, 'category_id', v_cat, 'check_in', ci, 'check_out', co, 'source_id', src.id,
                                        'nightly_rate_halalas', v_ovr, 'discount_halalas', v_disc));
  -- a manual nightly price under what the stay would cost is a discount by another name: the owner's or a manager's
  if v_ovr is not null and (q->>'rent_gross')::bigint < (q->>'computed_rent')::bigint and not fn_has_role('owner','manager') then
    raise exception 'FORBIDDEN: rate below the quoted price requires manager';
  end if;
  if v_disc > 0 and coalesce(trim(p->>'discount_reason'), '') = '' then raise exception 'VALIDATION: discount_reason'; end if;
  perform fn_check_discount(v_cat, v_branch, (q->>'nights')::int, (q->>'rent_gross')::bigint, 0, v_disc, false);
  v_status := case when coalesce((p->>'confirm')::boolean, true) then 'confirmed' else 'pending_verification' end;

  -- the guest profile: the one chosen, else the one with this phone, else a new one (never matched by name alone, never merged)
  if v_profile is not null then
    select * into gp from guest_profiles where id = v_profile and organization_id = fn_user_org_id() and fn_profile_visible(id);   -- 0152: only a profile this staff member may see
    if not found then raise exception 'VALIDATION: guest_profile'; end if;
    if v_phone is null then v_phone := fn_check_phone(gp.phone, true); end if;   -- 0047: the profile's phone, itself valid
  elsif not v_new_profile and v_phone is not null then
    select * into gp from guest_profiles where organization_id = fn_user_org_id() and fn_profile_visible(id)   -- 0152: never link to a profile of a branch the caller cannot see
       and (phone = v_phone or (fn_normalize_phone(v_phone) is not null and fn_normalize_phone(phone) = fn_normalize_phone(v_phone)))
     order by created_at limit 1;
  end if;
  if gp.id is null then
    insert into guest_profiles(organization_id, full_name, phone, nationality) values (fn_user_org_id(), v_name, v_phone, p->>'nationality') returning * into gp;
  end if;

  insert into reservations(organization_id, branch_id, external_ref, source_id, status, booking_type, company_name, visit_purpose, check_in, check_out, adults, companions,
                           room_category_id, nightly_rate_halalas, price_basis, notes, created_by, identity_status, payment_status, expected_arrival_time, expected_departure_time, group_ref,
                           platform_booked_on, platform_collects)
  values (fn_user_org_id(), v_branch, ext, src.id, v_status, coalesce(p->>'booking_type','individual'), p->>'company_name', p->>'visit_purpose', ci, co, v_adults, v_comp,
          v_cat, (q->>'nightly_rate')::bigint, q->>'basis', p->>'notes', fn_staff_id(), 'not_started', 'pending', v_arr, v_dep, p_group_ref,
          case when platform then v_booked end, case when platform then v_collects end) returning * into r;

  perform fn_record_stay_restriction(r.id, r.branch_id, v_rdisp, v_rreason, 'full', src.code, ext);   -- 0158
  insert into reservation_guests(reservation_id, guest_profile_id, is_primary, full_name, phone, nationality) values (r.id, gp.id, true, v_name, v_phone, p->>'nationality');
  -- companions: identity stays 'not_started' until the document is matched at arrival (G-identity)
  for d in select * from jsonb_array_elements(v_details) loop
    insert into reservation_guests(reservation_id, is_primary, full_name, relationship, nationality, phone)
    values (r.id, false, trim(d->>'full_name'), nullif(trim(d->>'relationship'),''), nullif(trim(d->>'nationality'),''), fn_check_phone(nullif(trim(d->>'phone'),''), false));
  end loop;

  perform fn_book_nights(r.id, q->'runs', 'إيجار');
  if v_disc > 0 then
    perform fn_add_charge(r.id, 'discount', trim(p->>'discount_reason'), 1, v_disc, true, trim(p->>'discount_reason'));
  end if;
  if v_room is not null then
    if not fn_room_available(v_room, ci, co) then raise exception 'ROOM_NOT_AVAILABLE'; end if;
    perform fn_allocate(r.id, v_room, ci, co, 'create');
  end if;
  f := fn_recompute_reservation_finance(r.id);
  -- decision 4: the platform collected the stay → its receipt «آجل عبر المنصات», matched later against the platform's deposit
  if platform and v_collects and (f->>'total')::bigint > 0 then
    vch := fn_create_voucher(jsonb_build_object('kind', 'receipt', 'reservation_id', r.id, 'amount_halalas', (f->>'total')::bigint, 'method', 'ota_deferred',
                                                'reference', ext, 'note', 'قبضته المنصة عند الحجز', 'idempotency_key', 'platform-collect:' || r.id));
  end if;
  perform fn_audit_change(r.branch_id, 'reservation.created', 'reservation', r.id, null,
    jsonb_build_object('internal_ref', r.internal_ref, 'source', src.code, 'external_ref', ext, 'check_in', ci, 'check_out', co, 'room_id', v_room, 'quote', q,
                       'arrival_time', v_arr, 'departure_time', v_dep, 'companions', v_comp, 'group_ref', p_group_ref, 'guest_profile_id', gp.id,
                       'platform_booked_on', r.platform_booked_on, 'platform_collects', r.platform_collects, 'platform_voucher', vch->>'number'));
  return jsonb_build_object('ok', true, 'id', r.id, 'internal_ref', r.internal_ref, 'quote', q, 'group_ref', p_group_ref, 'guest_profile_id', gp.id,
                            'platform_voucher', vch->>'number');
exception when unique_violation or exclusion_violation then
  get stacked diagnostics v_con = constraint_name;
  if v_con in ('uniq_reservation_source_ref', 'excl_reservation_source_ref') then raise exception 'DUPLICATE_EXTERNAL_REF'; end if;
  raise;
end $function$
;

-- ---------------------------------------------------------------- amendment core (the old internal body plus the restriction lines), internal only
CREATE OR REPLACE FUNCTION public.fn_amend_stay_core(p_reservation uuid, p_new_check_out date, p_pricing_mode text, p_reason text, p_staff_rules boolean, p_override_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r reservations%rowtype; a reservation_allocations%rowtype; delta int; before jsonb; runs jsonb; platform boolean; last_price bigint; refund bigint; v_rdisp jsonb;
begin
  select * into r from reservations where id = p_reservation for update;
  if not found then raise exception 'RESERVATION_NOT_FOUND'; end if;
  if r.status not in ('confirmed','checked_in','pending_verification') then raise exception 'RESERVATION_STATUS_INVALID'; end if;
  if p_new_check_out <= r.check_in then raise exception 'VALIDATION: dates'; end if;
  if p_staff_rules and r.status = 'checked_in' and p_new_check_out <= fn_branch_today(r.branch_id) and p_new_check_out < r.check_out then raise exception 'VALIDATION: checkout_in_past'; end if;
  delta := p_new_check_out - r.check_out;
  if delta = 0 then return jsonb_build_object('ok', true, 'unchanged', true); end if;
  -- 0158: only the ADDED nights, stop sell only (arrival and minimum stay belong to the original arrival); shortening is never blocked
  if delta > 0 then
    v_rdisp := fn_enforce_stay_restrictions(r.branch_id, r.room_category_id, r.check_out, p_new_check_out, fn_stay_restriction_mode(r.source_id, r.external_ref, r.organization_id), p_override_reason, 'extend');
  end if;
  -- decision 3: a night unpaid past its deadline stops the extension until it is paid or a reason is recorded
  if delta > 0 and r.status = 'checked_in' and fn_overdue_blocked(r.id) then
    raise exception 'PAYMENT_OVERDUE: a night is unpaid past its deadline';
  end if;
  -- leaving a weekly or monthly stay early is settled by the owner or a manager (decision 15)
  if p_staff_rules and delta < 0 and r.price_basis in ('weekly', 'monthly') and not fn_has_role('owner','manager') then
    raise exception 'FORBIDDEN: shortening a weekly or monthly stay requires manager';
  end if;
  before := jsonb_build_object('check_out', r.check_out, 'total_halalas', r.total_halalas);
  perform fn_ensure_nights(r.id);

  -- allocation: extend the current active allocation (exclusion constraint guards the added period)
  select * into a from reservation_allocations where reservation_id = r.id and status = 'active' order by to_date desc limit 1 for update;
  if found then
    if a.to_date <> r.check_out then raise exception 'ALLOCATION_MISMATCH: active allocation does not end at check_out'; end if;
    if a.to_date = r.check_out then
      if p_new_check_out <= a.from_date then raise exception 'VALIDATION: dates'; end if;
      begin
        update reservation_allocations set to_date = p_new_check_out where id = a.id;
      exception when exclusion_violation then
        raise exception 'ALLOCATION_CONFLICT: room is allocated during the added period' using errcode = '23P01';
      end;
    end if;
  end if;

  if delta > 0 then
    -- keep_rate: the added nights at the stay's last night's price; reprice: the calendar's prices for those nights
    -- (an extension is never re-priced as a weekly or monthly stay — that price is fixed when the stay is made)
    if p_pricing_mode = 'keep_rate' then
      select price_halalas into last_price from reservation_nights where reservation_id = r.id and status = 'active' order by night desc limit 1;
      runs := jsonb_build_array(jsonb_build_object('from', r.check_out, 'to', p_new_check_out, 'nights', delta,
                                                   'price', coalesce(last_price, r.nightly_rate_halalas), 'basis', 'kept'));
    else
      platform := exists (select 1 from booking_sources s where s.id = r.source_id and s.kind <> 'direct');
      runs := fn_stay_runs(r.room_category_id, r.check_out, p_new_check_out, platform, null, false);
    end if;
    perform fn_book_nights(r.id, runs, 'تمديد', p_reason);
  else
    -- the refund is exactly the removed nights' prices; the nights keep their rows, marked removed
    select coalesce(sum(price_halalas), 0) into refund from reservation_nights
    where reservation_id = r.id and status = 'active' and night >= p_new_check_out and night < r.check_out;
    update reservation_nights set status = 'removed', removed_at = now(), removed_by = fn_staff_id(), removed_reason = p_reason
    where reservation_id = r.id and status = 'active' and night >= p_new_check_out and night < r.check_out;
    perform fn_add_charge(r.id, 'adjustment', 'تقصير الإقامة ' || fn_ar_nights(abs(delta)), 1, -refund, true, p_reason, null, p_new_check_out, r.check_out);
  end if;
  -- (the guest's choice, the late hours and the departure's instructions belong to the day of departure: a new day asks
  -- again, sells its own hours and shows its instructions again)
  update reservations set check_out = p_new_check_out,
         nightly_rate_halalas = coalesce((select round(avg(price_halalas))::bigint from reservation_nights where reservation_id = r.id and status = 'active'), nightly_rate_halalas),
         checkout_choice = null, checkout_choice_at = null, late_checkout_until = null, departure_instructions_at = null,
         version = version + 1, updated_at = now()
  where id = r.id;
  perform fn_recompute_reservation_finance(r.id);
  perform fn_audit_change(r.branch_id, 'reservation.departure_changed', 'reservation', r.id, before,
    jsonb_build_object('check_out', p_new_check_out, 'total_halalas', (select total_halalas from reservations where id = r.id), 'delta_nights', delta,
                       'pricing_mode', p_pricing_mode, 'nights', case when delta > 0 then runs else jsonb_build_object('refunded_halalas', refund) end), p_reason);
  if delta > 0 then
    perform fn_record_stay_restriction(r.id, r.branch_id, v_rdisp, p_override_reason, 'extend', (select s.code from booking_sources s where s.id = r.source_id), r.external_ref);
  end if;
  return jsonb_build_object('ok', true, 'delta_nights', delta, 'finance', fn_reservation_finance_internal(r.id));
end $function$
;

revoke all on function fn_amend_stay_core(uuid, date, text, text, boolean, text) from public, anon, authenticated;

-- fn_amend_stay_internal keeps its signature and now delegates with no override (callers: fn_staff_amend_stay, fn_checkout_choose,
-- fn_extension_release, the AI operations proposal). The override is carried ONLY as the argument p_override_reason of the core,
-- passed by fn_staff_amend_stay_override after its own role check; no session setting can lift the check.
create or replace function fn_amend_stay_internal(p_reservation uuid, p_new_check_out date, p_pricing_mode text, p_reason text, p_staff_rules boolean) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  return fn_amend_stay_core(p_reservation, p_new_check_out, p_pricing_mode, p_reason, p_staff_rules, null);
end $$;

-- the owner's or a manager's extension that may override a stop-sell night, with a recorded reason
create or replace function fn_staff_amend_stay_override(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r reservations%rowtype; v_res uuid := nullif(p->>'reservation_id', '')::uuid; v_co date := nullif(p->>'new_check_out', '')::date;
        v_mode text := p->>'pricing_mode'; v_reason text := p->>'reason'; v_ver int := nullif(p->>'expected_version', '')::int;
        v_ovr text := nullif(btrim(coalesce(p->>'restriction_override_reason', '')), '');
begin
  perform fn_require_cap('stay.extend');
  if coalesce(trim(v_reason), '') = '' then raise exception 'VALIDATION: reason'; end if;
  if v_mode not in ('keep_rate', 'reprice') then raise exception 'VALIDATION: pricing_mode'; end if;
  select * into r from reservations where id = v_res for update;
  if not found then raise exception 'RESERVATION_NOT_FOUND'; end if;
  perform fn_require_branch(r.branch_id);
  if not fn_has_role('owner', 'manager') then raise exception 'FORBIDDEN: restriction_override' using errcode = '42501'; end if;
  perform fn_check_version_strict(r.version, v_ver);
  return fn_amend_stay_core(v_res, v_co, v_mode, v_reason, true, v_ovr);   -- a reason shorter than 3 characters lifts nothing: the normal block applies
end $$;
revoke all on function fn_staff_amend_stay_override(jsonb) from public, anon;
grant execute on function fn_staff_amend_stay_override(jsonb) to authenticated;

-- is the night after this stay's check-out stop-sold (and would the extension be refused)? Internal, no caller guard: the guest journey has no staff identity.
-- An external stay with a platform number is recorded, not refused, so its night stays offered.
create or replace function fn_extension_night_blocked(p_reservation uuid) returns boolean
language plpgsql stable security definer set search_path = public as $$
declare r reservations%rowtype;
begin
  select * into r from reservations where id = p_reservation;
  if not found then return false; end if;
  if fn_stay_restriction_mode(r.source_id, r.external_ref, r.organization_id) = 'record_and_review' then return false; end if;
  return exists (select 1 from jsonb_array_elements(fn_stay_restrictions_raw(r.branch_id, r.room_category_id, r.check_out, r.check_out + 1)) e where e->>'rule' = 'stop_sell');
end $$;
revoke all on function fn_extension_night_blocked(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------- the guest's checkout offer (same signature; one condition added to night.available)
create or replace function fn_checkout_offer(p_reservation uuid, p_at timestamptz default now()) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare r reservations%rowtype; b branches%rowtype; s branch_journey_settings%rowtype; v_today date; v_now time; v_open boolean; night_ok boolean := false;
        v_night bigint; night_net bigint; night_tax bigint; next_arrival boolean; limit_end time; hours_max int := 0; req stay_extension_requests%rowtype;
        hour_net bigint; hour_tax bigint; v_have int := 0; v_min int := 1; v_late_now int := 0; v_paid_end time;
begin
  select * into r from reservations where id = p_reservation;
  if not found then raise exception 'RESERVATION_NOT_FOUND'; end if;
  select * into b from branches where id = r.branch_id;
  select * into s from branch_journey_settings where branch_id = r.branch_id;
  v_today := (p_at at time zone coalesce(b.timezone, 'Asia/Riyadh'))::date;
  v_now := (p_at at time zone coalesce(b.timezone, 'Asia/Riyadh'))::time;
  v_open := r.status = 'checked_in' and r.room_id is not null and r.check_out = v_today and r.guest_departed_at is null;
  select * into req from stay_extension_requests where reservation_id = r.id order by created_at desc limit 1;
  if v_open then
    select n.price_halalas into v_night from reservation_nights n where n.reservation_id = r.id and n.status = 'active' order by n.night desc limit 1;
    v_night := coalesce(v_night, r.nightly_rate_halalas, 0);
    select * into night_net, night_tax from fn_reservation_tax(r.id, v_night, true);
    -- (late hours already taken today: the day ends with them, not with a night more)
    night_ok := v_night > 0 and r.late_checkout_until is null and fn_room_free_internal(r.room_id, r.check_out, r.check_out + 1, r.id) and not fn_overdue_blocked(r.id)
                  and not fn_extension_night_blocked(r.id);   -- 0158: a stop-sold night is not offered (unless an external stay would be recorded)
    next_arrival := exists (select 1 from reservation_allocations a where a.room_id = r.room_id and a.status = 'active' and a.from_date = v_today and a.reservation_id <> r.id);
    limit_end := case when next_arrival then b.check_in_time - make_interval(mins => s.cleaning_buffer_minutes) else time '24:00' end;
    if limit_end > s.free_checkout_until then
      hours_max := floor(extract(epoch from (limit_end - s.free_checkout_until)) / 3600)::int;
    end if;
    if r.late_checkout_until is not null and r.late_checkout_until > s.free_checkout_until then
      v_have := ceil(extract(epoch from (r.late_checkout_until - s.free_checkout_until)) / 3600)::int;
    end if;
    v_min := greatest(v_have + 1, case when v_now > s.free_checkout_until then ceil(extract(epoch from (v_now - s.free_checkout_until)) / 3600)::int else 1 end);
    -- the hours a departure now would add (fn_departure_confirm): begun after the free hour and after the hours bought
    v_paid_end := greatest(s.free_checkout_until, coalesce(r.late_checkout_until, s.free_checkout_until));
    if v_now > v_paid_end then v_late_now := ceil(extract(epoch from (v_now - v_paid_end)) / 3600)::int; end if;
    select * into hour_net, hour_tax from fn_charge_tax(r.id, 'services', s.late_hour_price_halalas, true);
  end if;
  return jsonb_build_object(
    'open', v_open, 'status', r.status, 'check_out', r.check_out, 'room_number', (select room_number from rooms where id = r.room_id),
    'free_until', to_char(s.free_checkout_until, 'HH24:MI'), 'check_out_time', to_char(b.check_out_time, 'HH24:MI'),
    'night', jsonb_build_object('available', night_ok, 'price_halalas', case when v_open then night_net + night_tax end),
    'hours', jsonb_build_object('max', hours_max, 'min', v_min, 'have', v_have, 'late_now', v_late_now, 'price_halalas', case when v_open then hour_net + hour_tax end,
                                'until_limit', case when v_open and hours_max > 0 then fn_late_until(s.free_checkout_until, hours_max) end,
                                'next_guest', coalesce(next_arrival, false)),
    'on_time_open', v_open and v_now <= s.free_checkout_until,
    'hold_minutes', s.hold_minutes, 'choice', r.checkout_choice, 'late_checkout_until', to_char(r.late_checkout_until, 'HH24:MI'),
    'instructions', s.checkout_instructions, 'instructions_at', r.departure_instructions_at, 'departed_at', r.guest_departed_at,
    'guide_checkout', r.room_id is not null and jsonb_array_length(fn_unit_guide(r.room_id, 'checkout')) > 0,   -- 0071 key, kept
    'deposit_halalas', r.deposit_balance_halalas, 'refund_hours', s.deposit_refund_hours, 'balance_due', r.balance_due_halalas,
    'request', case when req.id is null then null else jsonb_build_object('id', req.id, 'kind', req.kind, 'hours', req.hours, 'late_until', to_char(req.late_until, 'HH24:MI'),
                                                                          'amount_halalas', req.amount_halalas, 'status', req.status, 'hold_until', req.hold_until) end);
end $$;
revoke all on function fn_checkout_offer(uuid, timestamptz) from public, anon, authenticated;

-- ---------------------------------------------------------------- room switch: the old body becomes the core (extra argument: the override reason), the old signature a wrapper
-- ---------------------------------------------------------------- room switch (same signature, one block added)
CREATE OR REPLACE FUNCTION public.fn_staff_switch_room_core(p_reservation uuid, p_room uuid, p_effective date, p_reason text, p_expected_version integer, p_override_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare r reservations%rowtype; old reservation_allocations%rowtype; eff date; old_room uuid; new_rm rooms%rowtype; new_kb boolean;
        v_reprice boolean; v_old_sum bigint := 0; v_new_sum bigint := 0; v_runs jsonb; v_platform boolean; v_rdisp jsonb;
begin
  perform fn_require_cap('room.assign');
  if coalesce(trim(p_reason),'') = '' then raise exception 'VALIDATION: reason'; end if;
  select * into r from reservations where id = p_reservation for update;
  if not found then raise exception 'RESERVATION_NOT_FOUND'; end if;
  perform fn_require_branch(r.branch_id);
  perform fn_check_version_strict(r.version, p_expected_version);
  if r.status not in ('confirmed','checked_in','pending_verification') then raise exception 'RESERVATION_STATUS_INVALID'; end if;
  eff := coalesce(p_effective, greatest(fn_branch_today(r.branch_id), r.check_in));
  if eff < r.check_in or eff >= r.check_out then raise exception 'VALIDATION: effective_date'; end if;
  if r.status = 'checked_in' and eff > fn_branch_today(r.branch_id) then raise exception 'VALIDATION: effective_date'; end if;   -- a resident moves now, not in the future
  select * into new_rm from rooms where id = p_room;
  if not found or new_rm.branch_id <> r.branch_id then raise exception 'ROOM_NOT_FOUND'; end if;            -- R06
  if r.room_id = p_room then raise exception 'SAME_ROOM'; end if;
  if r.status = 'checked_in' and new_rm.cleanliness <> 'clean' then raise exception 'ROOM_NOT_CLEAN'; end if;
  if r.adults + r.companions > (select max_capacity from room_categories where id = new_rm.category_id) then raise exception 'CAPACITY_EXCEEDED'; end if;
  -- 0158: a stay not yet arrived that moves to ANOTHER unit type is re-sold by that type for its remaining nights (B5 re-pricing below):
  -- stop sell on the new type blocks, lifted only by an owner or manager through fn_staff_switch_room_override. A resident's move keeps its price and is operational, so it is exempt. No external recording.
  if r.room_category_id <> new_rm.category_id and r.status in ('confirmed','pending_verification') then
    v_rdisp := fn_enforce_stay_restrictions(r.branch_id, new_rm.category_id, eff, r.check_out, 'block', p_override_reason, 'switch');
  end if;

  -- lock rooms in a fixed order to avoid deadlocks when two switches cross
  perform 1 from rooms where id in (p_room, r.room_id) order by id for update;

  select * into old from reservation_allocations where reservation_id = r.id and status = 'active' and daterange(from_date, to_date, '[)') @> eff for update;
  if found then
    if old.room_id = p_room then raise exception 'SAME_ROOM'; end if;
    old_room := old.room_id;
    if old.from_date = eff then
      update reservation_allocations set status = 'cancelled', closed_at = now(), reason = coalesce(reason,'') || ' | switched' where id = old.id;
    else
      update reservation_allocations set to_date = eff, status = case when eff <= fn_branch_today(r.branch_id) and r.status = 'checked_in' then 'closed' else 'active' end,
             closed_at = case when eff <= fn_branch_today(r.branch_id) and r.status = 'checked_in' then now() end where id = old.id;
    end if;
    if r.status = 'checked_in' then
      update rooms set status = 'cleaning', cleanliness = 'dirty' where id = old_room;
      insert into housekeeping_tasks(organization_id, branch_id, room_id, task_type_id, task_type_name_snapshot, reservation_id, priority, description, created_by)
      select r.organization_id, r.branch_id, old_room, t.id, t.name, r.id, 'high', 'تبديل وحدة', fn_staff_id() from task_types t where t.id = fn_room_cleaning_type(r.branch_id);
      update keyboxes set code_status = 'needs_change', field_tested = false where room_id = old_room;
    else
      update rooms set status = 'available' where id = old_room and status = 'reserved';
    end if;
  end if;

  -- B5 (the owner's decision): before check-in, a unit of another type re-prices the nights from the effective day by the
  -- new type (calendar, platform price for a platform booking). The old nights keep their rows, marked removed, and are
  -- refunded by one adjustment; the new nights are booked as rent. A stay the platform collected is re-priced too (the
  -- owner's decision, 30 Oct): its deferred receipt stays, and the difference shows as owed by the guest or to them. A
  -- resident's switch keeps the price (a difference is an explicit adjustment).
  v_reprice := r.status in ('confirmed','pending_verification') and r.room_category_id <> new_rm.category_id;
  update reservations set room_category_id = new_rm.category_id where id = r.id and r.room_category_id <> new_rm.category_id;
  perform fn_allocate(r.id, p_room, eff, r.check_out, 'switch: ' || p_reason);
  if v_reprice then
    perform fn_ensure_nights(r.id);
    select coalesce(sum(price_halalas), 0) into v_old_sum from reservation_nights
    where reservation_id = r.id and status = 'active' and night >= eff and night < r.check_out;
    update reservation_nights set status = 'removed', removed_at = now(), removed_by = fn_staff_id(), removed_reason = 'تبديل وحدة: ' || p_reason
    where reservation_id = r.id and status = 'active' and night >= eff and night < r.check_out;
    if v_old_sum <> 0 then
      perform fn_add_charge(r.id, 'adjustment', 'تبديل وحدة: إلغاء سعر النوع السابق', 1, -v_old_sum, true, p_reason, null, eff, r.check_out);
    end if;
    v_platform := exists (select 1 from booking_sources s where s.id = r.source_id and s.kind <> 'direct');
    v_runs := fn_stay_runs(new_rm.category_id, eff, r.check_out, v_platform, null, eff = r.check_in);
    v_new_sum := fn_book_nights(r.id, v_runs, 'تبديل وحدة', p_reason);
    -- the stay's discounts never exceed its rent after a cheaper type (a discount is reviewed again, not carried below zero)
    if coalesce((select sum(-total_halalas) from reservation_charges where reservation_id = r.id and kind = 'discount'), 0)
       > (select coalesce(sum(price_halalas), 0) from reservation_nights where reservation_id = r.id and status = 'active') then
      raise exception 'VALIDATION: discount_exceeds_rent';
    end if;
    -- a whole stay moved takes the basis its new nights carry (decision 15 reads it when the stay is shortened)
    update reservations set nightly_rate_halalas = coalesce((select round(avg(price_halalas))::bigint from reservation_nights where reservation_id = r.id and status = 'active'), nightly_rate_halalas),
           price_basis = case when eff = r.check_in and price_basis <> 'manual' then
                           case when exists (select 1 from jsonb_array_elements(v_runs) x where x->>'basis' = 'monthly') then 'monthly'
                                when exists (select 1 from jsonb_array_elements(v_runs) x where x->>'basis' = 'weekly') then 'weekly' else 'daily' end
                         else price_basis end
    where id = r.id;
    perform fn_recompute_reservation_finance(r.id);
  end if;
  new_kb := exists (select 1 from keyboxes where room_id = p_room);
  if r.status = 'checked_in' then
    update rooms set status = 'occupied' where id = p_room;
    update reservations set access_status = case when new_kb then 'approved' else 'key_handed' end::access_status, keybox_delivered = false where id = r.id;
  end if;
  update reservations set version = version + 1, updated_at = now() where id = r.id;
  perform fn_audit_change(r.branch_id, 'reservation.room_switched', 'reservation', r.id, jsonb_build_object('room_id', old_room, 'category_id', r.room_category_id, 'total_halalas', r.total_halalas),
    jsonb_build_object('room_id', p_room, 'effective', eff, 'category_id', new_rm.category_id, 'repriced', v_reprice,
                       'old_nights_halalas', v_old_sum, 'new_nights_halalas', v_new_sum, 'total_halalas', (select total_halalas from reservations where id = r.id)), p_reason);
  if v_rdisp is not null then
    perform fn_record_stay_restriction(r.id, r.branch_id, v_rdisp, p_override_reason, 'switch', null, null);
  end if;
  return jsonb_build_object('ok', true, 'from_room', old_room, 'to_room', p_room, 'effective', eff,
                            'entry_code_review_required', r.status = 'checked_in', 'code_delivery_required', r.status = 'checked_in' and new_kb,
                            'repriced', v_reprice, 'price_delta_halalas', v_new_sum - v_old_sum,
                            'price_kept_reason', case when v_reprice then null when r.room_category_id = new_rm.category_id then 'same_type'
                                                      else 'in_house' end);
end $function$
;

revoke all on function fn_staff_switch_room_core(uuid, uuid, date, text, integer, text) from public, anon, authenticated;

-- same arguments as before, no override. Guards first (as 0157), the core re-checks everything.
create or replace function fn_staff_switch_room(p_reservation uuid, p_room uuid, p_effective date, p_reason text, p_expected_version integer default null) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare r reservations%rowtype;
begin
  perform fn_require_cap('room.assign');
  select * into r from reservations where id = p_reservation;
  if found then perform fn_require_branch(r.branch_id); end if;
  return fn_staff_switch_room_core(p_reservation, p_room, p_effective, p_reason, p_expected_version, null);
end $$;

-- owner or manager moving a not-yet-arrived stay into a type that is stop-sold on a remaining night, with a recorded reason (3 to 500 chars)
create or replace function fn_staff_switch_room_override(p jsonb) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare r reservations%rowtype; v_res uuid := nullif(p->>'reservation_id', '')::uuid;
begin
  perform fn_require_cap('room.assign');
  select * into r from reservations where id = v_res;
  if found then perform fn_require_branch(r.branch_id); end if;
  if not fn_has_role('owner', 'manager') then raise exception 'FORBIDDEN: restriction_override' using errcode = '42501'; end if;
  return fn_staff_switch_room_core(v_res, nullif(p->>'room_id', '')::uuid, nullif(p->>'effective_date', '')::date, p->>'reason',
                                   nullif(p->>'expected_version', '')::int, nullif(btrim(coalesce(p->>'restriction_override_reason', '')), ''));
end $$;
revoke all on function fn_staff_switch_room_override(jsonb) from public, anon;
grant execute on function fn_staff_switch_room_override(jsonb) to authenticated;

-- the log reads the new events in Arabic (src/lib/auditLabels.ts carries the same lines; tests/unit/audit_labels.test.ts diffs them)
create or replace function fn_audit_restriction_label(p_action text) returns text
language sql immutable set search_path = public as $$
  select case p_action
      when 'rates.restrictions_updated' then 'تعديل قيود الإقامة'
      when 'reservation.restriction_override' then 'تجاوز قيد إقامة بسبب مسجّل'
      when 'reservation.restriction_recorded' then 'تسجيل حجز يخالف قيود الإقامة'
      else null
    end;
$$;
revoke all on function fn_audit_restriction_label(text) from public, anon;
grant execute on function fn_audit_restriction_label(text) to authenticated, service_role;

-- fn_audit_action_label asks it after the unit licence (0075's way: one line added to the definition in force, once)
do $$
declare fn oid; def text; n int;
        old_p constant text := $a$    fn_audit_unit_label(p_action),$a$;
        new_p constant text := $b$    fn_audit_unit_label(p_action),
    fn_audit_restriction_label(p_action),$b$;
begin
  select p.oid into fn from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = 'fn_audit_action_label';
  def := pg_get_functiondef(fn);
  if position('fn_audit_restriction_label(p_action)' in def) > 0 then return; end if;
  n := (length(def) - length(replace(def, old_p, ''))) / length(old_p);
  if n <> 1 then raise exception '0158: the unit line of fn_audit_action_label was found % times, not once', n; end if;
  execute replace(def, old_p, new_p);
end $$;
