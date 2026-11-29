-- 0164 (number proposed): branch-scoped rate-write serialization over 0163. NOT APPLIED. 64-bit key hashtextextended('rate_write:'||branch,9902).
-- Replaces fn_season_apply (no cross-tenant table locks), the two rate RPCs, the category RPC and the archive body (live 0132 + key lines), and adds the four backstop triggers.
-- Source: branch-key-composed-v3 SQL sha256 1e85a739...; archive body = live 0132 + key lines + branch recheck. Rollback: tests/sql/rollback files named in the release plan.

create or replace function public.fn_rate_calendar_set(p jsonb)
returns jsonb language plpgsql security definer set search_path to 'public' as $function$
declare v_branch uuid := (p->>'branch_id')::uuid; today date; cats uuid[]; wd int[]; d0 date := nullif(p->>'from', '')::date; d1 date := nullif(p->>'to', '')::date;
        v_cells jsonb := p->'cells'; v_clear text := case when p->>'clear' = 'true' then 'both' when p->>'clear' in ('price', 'platform') then p->>'clear' end;
        set_p boolean := nullif(p->>'price_halalas', '') is not null; set_pp boolean := nullif(p->>'platform_price_halalas', '') is not null;
        v_p bigint := nullif(p->>'price_halalas', '')::bigint; v_pp bigint := nullif(p->>'platform_price_halalas', '')::bigint;
        x record; old_p bigint; old_pp bigint; new_p bigint; new_pp bigint; n int := 0; seen int := 0; before jsonb := '[]'::jsonb; checked uuid[] := '{}';
begin
  perform fn_require_cap('rates');
  perform fn_require_branch(v_branch);
  -- branch-scoped write serialization (9902 prototype): every writer of this branch's rate rows passes here
  -- BEFORE any state read, so same-branch writers — the season apply included — see each other's committed
  -- state in order, and other branches and tenants are never blocked. «rate_write:» is unique among the
  -- system's advisory-lock prefixes; xact-scoped, re-entrant inside a caller's own transaction.
  perform pg_advisory_xact_lock(hashtextextended('rate_write:' || v_branch::text, 9902));
  today := fn_branch_today(v_branch);
  if v_clear is null and not set_p and not set_pp then raise exception 'VALIDATION: price'; end if;
  if (set_p and v_p <= 0) or (set_pp and v_pp <= 0) then raise exception 'VALIDATION: amount'; end if;
  if v_cells is not null and jsonb_typeof(v_cells) <> 'array' then raise exception 'VALIDATION: cells'; end if;
  if v_cells is null then
    if d0 is null or d1 is null or d1 < d0 or d1 - d0 > 731 then raise exception 'VALIDATION: range'; end if;
    select array_agg(value::uuid) into cats from jsonb_array_elements_text(coalesce(p->'category_ids', '[]'::jsonb));
    if cats is null then raise exception 'VALIDATION: categories'; end if;
    if p ? 'weekdays' and jsonb_typeof(p->'weekdays') = 'array' and jsonb_array_length(p->'weekdays') > 0 then
      select array_agg(value::int) into wd from jsonb_array_elements_text(p->'weekdays');
    end if;
  end if;
  for x in
    select c.id as category_id, c.min_nightly_halalas as min_p, c.price_mode, t.night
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
    if set_p and x.min_p is not null and v_p < x.min_p then raise exception 'VALIDATION: below_minimum'; end if;
    if set_pp and x.price_mode = 'by_channel' and x.min_p is not null and v_pp < x.min_p then raise exception 'VALIDATION: below_minimum'; end if;
    if not (x.category_id = any(checked)) then
      if set_p then perform fn_check_price_band(x.category_id, v_p, 'both'); end if;
      if set_pp and x.price_mode = 'by_channel' then perform fn_check_price_band(x.category_id, v_pp, 'both'); end if;
      checked := array_append(checked, x.category_id);
    end if;
    select price_halalas, platform_price_halalas into old_p, old_pp from rate_calendar where category_id = x.category_id and night = x.night;
    if not found then old_p := null; old_pp := null; end if;
    new_p := case when v_clear in ('both', 'price') then null when set_p then v_p else old_p end;
    new_pp := case when v_clear in ('both', 'platform') then null when set_pp and x.price_mode = 'by_channel' then v_pp else old_pp end;
    if new_p is distinct from old_p or new_pp is distinct from old_pp then
      insert into rate_calendar(organization_id, branch_id, category_id, night, price_halalas, platform_price_halalas, updated_by)
      values (fn_user_org_id(), v_branch, x.category_id, x.night, new_p, new_pp, fn_staff_id())
      on conflict (category_id, night) do update set price_halalas = excluded.price_halalas, platform_price_halalas = excluded.platform_price_halalas,
                                                      updated_by = excluded.updated_by, updated_at = now();
      n := n + 1;
      if n <= 400 then
        before := before || jsonb_build_array(jsonb_build_object('category_id', x.category_id, 'night', x.night, 'price', old_p, 'platform_price', old_pp));
      end if;
    end if;
  end loop;
  if seen = 0 then raise exception 'VALIDATION: cells'; end if;
  if n > 0 then
    perform fn_audit_change(v_branch, 'rates.updated', 'rate_calendar', v_branch,
      jsonb_build_object('cells', before, 'more', greatest(n - 400, 0)),
      jsonb_build_object('changed', n, 'price_halalas', case when v_clear in ('both', 'price') then null else v_p end,
                         'platform_price_halalas', case when v_clear in ('both', 'platform') then null else v_pp end, 'clear', v_clear, 'from', d0, 'to', d1, 'category_ids', to_jsonb(cats), 'weekdays', to_jsonb(wd), 'cells', v_cells is not null),
      nullif(trim(coalesce(p->>'reason', '')), ''));
  end if;
  return jsonb_build_object('ok', true, 'changed', n, 'matched', seen);
end $function$;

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
  -- branch-scoped write serialization (9902 prototype): every writer of this branch's rate rows passes here
  -- BEFORE any state read, so same-branch writers — the season apply included — see each other's committed
  -- state in order, and other branches and tenants are never blocked. «rate_write:» is unique among the
  -- system's advisory-lock prefixes; xact-scoped, re-entrant inside a caller's own transaction.
  perform pg_advisory_xact_lock(hashtextextended('rate_write:' || v_branch::text, 9902));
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

create or replace function public.fn_season_apply(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare s season_rules; v_overwrite boolean := coalesce((p->>'overwrite')::boolean, false);
        v_change int; v_conf int; v_write int; v_cells jsonb; wrote int := 0; r jsonb; v_digest text; v_prev_lt text;
begin
  select * into s from season_rules where id = nullif(p->>'season_id', '')::uuid and organization_id = fn_user_org_id();
  if not found or not s.enabled then raise exception 'VALIDATION: season'; end if;
  -- Drift exclusion against EVERY writer of THIS branch's rate rows (9902 prototype): the shared advisory
  -- branch key, taken only AFTER the caller's capability and branch scope are validated (no lock probes on
  -- foreign branches), BEFORE any state read. All app writers of the branch's rate rows hold it, so the digest
  -- recompute below sees a stable branch state, phantom inserts included; other branches and tenants are never
  -- blocked. Bounded wait: on contention the apply fails fast with a retryable error. A deadlock cycle would
  -- need two transactions locking two branch keys in opposite order; it is translated the same way.
  -- Bounded handling over the WHOLE atomic apply: the 2s lock_timeout covers the advisory wait AND every
  -- row-lock wait of the write phase, so a noncooperating direct writer (no advisory key) can delay the apply
  -- at most ~2s; any lock_not_available or deadlock anywhere in the function is translated to the same
  -- retryable season_busy with full rollback (function-level handler below), never a raw 55P03/40P01 and
  -- never an indefinite wait. The caller's prior lock_timeout is restored on success; on any error path the
  -- savepoint rollback cancels the SET LOCAL.
  perform fn_require_cap('rates');
  perform fn_require_branch(s.branch_id);
  v_prev_lt := current_setting('lock_timeout');
  perform set_config('lock_timeout', '2s', true);
  begin
    perform pg_advisory_xact_lock(hashtextextended('rate_write:' || s.branch_id::text, 9902));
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
  perform set_config('lock_timeout', v_prev_lt, true);
  return jsonb_build_object('ok', true, 'cells', jsonb_array_length(v_cells), 'rows_changed', wrote,
                            'conflicts_skipped', case when v_overwrite then 0 else v_conf end);
exception when lock_not_available or deadlock_detected then
  raise exception 'VALIDATION: season_busy';
end $$;

-- ---------------------------------------------------------------- compulsory backstop triggers (9903, composed)
create or replace function public.fn_rate_row_branch_key() returns trigger
language plpgsql set search_path = public as $$
declare b_old uuid; b_new uuid;
begin
  if TG_OP = 'DELETE' then
    perform pg_advisory_xact_lock(hashtextextended('rate_write:' || OLD.branch_id::text, 9902));
    return OLD;
  elsif TG_OP = 'INSERT' then
    perform pg_advisory_xact_lock(hashtextextended('rate_write:' || NEW.branch_id::text, 9902));
    return NEW;
  end if;
  b_old := OLD.branch_id; b_new := NEW.branch_id;
  if b_old = b_new then
    perform pg_advisory_xact_lock(hashtextextended('rate_write:' || b_new::text, 9902));
  else
    if b_old::text < b_new::text then
      perform pg_advisory_xact_lock(hashtextextended('rate_write:' || b_old::text, 9902));
      perform pg_advisory_xact_lock(hashtextextended('rate_write:' || b_new::text, 9902));
    else
      perform pg_advisory_xact_lock(hashtextextended('rate_write:' || b_new::text, 9902));
      perform pg_advisory_xact_lock(hashtextextended('rate_write:' || b_old::text, 9902));
    end if;
  end if;
  return NEW;
end $$;
revoke all on function public.fn_rate_row_branch_key() from public, anon, authenticated;  -- trigger function: EXECUTE is checked at CREATE TRIGGER (owner), not when a row write fires it

drop trigger if exists aa_rate_branch_key on rate_calendar;
create trigger aa_rate_branch_key before insert or update or delete on rate_calendar
  for each row execute function fn_rate_row_branch_key();
drop trigger if exists aa_rate_branch_key on rate_restrictions;
create trigger aa_rate_branch_key before insert or update or delete on rate_restrictions
  for each row execute function fn_rate_row_branch_key();
-- category scope: the plan reads room_categories(branch_id, archived_at) only, and the fingerprint hashes the
-- plan rows — VERIFIED against fn_season_plan/fn_season_fingerprint — so the UPDATE trigger needs to fire only
-- when the scope columns move (a rename or price edit no longer takes the key); INSERT/DELETE always move scope.
drop trigger if exists aa_category_scope_key_upd on room_categories;
create trigger aa_category_scope_key_upd before update on room_categories
  for each row when (old.branch_id is distinct from new.branch_id or old.archived_at is distinct from new.archived_at)
  execute function fn_rate_row_branch_key();
drop trigger if exists aa_category_scope_key_insdel on room_categories;
create trigger aa_category_scope_key_insdel before insert or delete on room_categories
  for each row execute function fn_rate_row_branch_key();

-- ---------------------------------------------------------------- category RPC pre-read consistency (0161 body + key)
CREATE OR REPLACE FUNCTION public.fn_admin_upsert_room_category(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare c room_categories%rowtype; v_id uuid := (p->>'id')::uuid; v_branch uuid := (p->>'branch_id')::uuid; before jsonb; affected int := 0; low int;
begin
  perform fn_require_definition_page('/admin/room-categories', case when nullif(p->>'id','') is null then 'add' else 'edit' end);
  -- 4.10: a negative capacity is refused here, not stored
  if (nullif(btrim(p->>'base_capacity'), '') is not null and btrim(p->>'base_capacity') ~ '^[-−–]') or (nullif(btrim(p->>'max_capacity'), '') is not null and btrim(p->>'max_capacity') ~ '^[-−–]') then raise exception 'VALIDATION: negative_value'; end if;
  if coalesce(trim(p->>'name_ar'),'') = '' then raise exception 'VALIDATION: name_ar'; end if;
  if (v_id is null and nullif(p->>'base_price_halalas', '') is null)
     or (nullif(p->>'base_price_halalas', '') is not null and (p->>'base_price_halalas')::bigint <= 0) then raise exception 'VALIDATION: base_price'; end if;
  if (nullif(p->>'weekly_price_halalas', '')::bigint <= 0) or (nullif(p->>'monthly_price_halalas', '')::bigint <= 0)
     or (nullif(p->>'min_nightly_halalas', '')::bigint <= 0) then raise exception 'VALIDATION: amount'; end if;
  if nullif(p->>'base_price_halalas', '')::bigint > 100000000 or nullif(p->>'min_nightly_halalas', '')::bigint > 100000000
     or nullif(p->>'weekly_price_halalas', '')::bigint > 700000000 or nullif(p->>'monthly_price_halalas', '')::bigint > 3000000000 then
    raise exception 'VALIDATION: amount_too_large';
  end if;
  if (p ? 'price_mode') and p->>'price_mode' not in ('unified', 'by_channel') then raise exception 'VALIDATION: price_mode'; end if;
  if v_id is null then
    perform fn_require_branch(v_branch);
    perform pg_advisory_xact_lock(hashtextextended('rate_write:' || v_branch::text, 9902));
    insert into room_categories(organization_id, branch_id, name_ar, name_en, description, base_capacity, max_capacity, base_price_halalas, amenities, is_public, sort_order,
                                weekly_price_halalas, monthly_price_halalas, min_nightly_halalas, price_mode)
    values (fn_user_org_id(), v_branch, trim(p->>'name_ar'), p->>'name_en', p->>'description', coalesce((p->>'base_capacity')::int,2), coalesce((p->>'max_capacity')::int,4),
            (p->>'base_price_halalas')::bigint, coalesce((select array_agg(x) from jsonb_array_elements_text(coalesce(p->'amenities','[]'::jsonb)) x), '{}'),
            coalesce((p->>'is_public')::boolean, true), coalesce((p->>'sort_order')::int, 0),
            nullif(p->>'weekly_price_halalas', '')::bigint, nullif(p->>'monthly_price_halalas', '')::bigint, nullif(p->>'min_nightly_halalas', '')::bigint,
            coalesce(p->>'price_mode', 'unified')) returning * into c;
    perform fn_audit_change(c.branch_id, 'room_category.created', 'room_category', c.id, null, to_jsonb(c));
  else
    select branch_id into v_branch from room_categories where id = v_id;
    if v_branch is null then raise exception 'NOT_FOUND'; end if;
    perform fn_require_branch(v_branch);
    perform pg_advisory_xact_lock(hashtextextended('rate_write:' || v_branch::text, 9902));
    select * into c from room_categories where id = v_id for update;
    if not found then raise exception 'NOT_FOUND'; end if;
    -- the scope read above is unlocked: if the row moved to another branch before the locked re-select,
    -- the key and the authorization we hold are for the wrong branch — refuse, never re-key under the row lock
    if c.branch_id is distinct from v_branch then raise exception 'VERSION_CONFLICT: record changed by another user' using errcode = '40001'; end if;
    perform fn_check_version_strict(c.version, (p->>'version')::int);
    before := to_jsonb(c);
    -- changing a price never reprices existing reservations (their nights and charges are snapshots)
    update room_categories set name_ar = trim(p->>'name_ar'), name_en = coalesce(p->>'name_en', name_en), description = coalesce(p->>'description', description),
      base_capacity = coalesce((p->>'base_capacity')::int, base_capacity), max_capacity = coalesce((p->>'max_capacity')::int, max_capacity),
      base_price_halalas = coalesce(nullif(p->>'base_price_halalas', '')::bigint, base_price_halalas),
      weekly_price_halalas = case when p ? 'weekly_price_halalas' then nullif(p->>'weekly_price_halalas', '')::bigint else weekly_price_halalas end,
      monthly_price_halalas = case when p ? 'monthly_price_halalas' then nullif(p->>'monthly_price_halalas', '')::bigint else monthly_price_halalas end,
      min_nightly_halalas = case when p ? 'min_nightly_halalas' then nullif(p->>'min_nightly_halalas', '')::bigint else min_nightly_halalas end,
      price_mode = coalesce(p->>'price_mode', price_mode),
      amenities = case when p ? 'amenities' then (select array_agg(x) from jsonb_array_elements_text(p->'amenities') x) else amenities end,
      is_public = coalesce((p->>'is_public')::boolean, is_public), is_active = coalesce((p->>'is_active')::boolean, is_active),
      sort_order = coalesce((p->>'sort_order')::int, sort_order), version = version + 1, updated_at = now()
    where id = c.id returning * into c;
    if c.max_capacity < c.base_capacity then raise exception 'VALIDATION: capacity'; end if;
    if c.max_capacity < (before->>'max_capacity')::int then
      affected := jsonb_array_length(fn_category_capacity_impact(c.id, c.max_capacity));
    end if;
  end if;
  -- no nightly price of the type under its minimum: the base price, the weekly and monthly prices per night, and the
  -- calendar's coming nights (decision 33: «ولا سعر تحت الأدنى»)
  if c.min_nightly_halalas is not null then
    if c.base_price_halalas < c.min_nightly_halalas
       or (c.weekly_price_halalas is not null and c.weekly_price_halalas::numeric / 7 < c.min_nightly_halalas)
       or (c.monthly_price_halalas is not null and c.monthly_price_halalas::numeric / 30 < c.min_nightly_halalas) then
      raise exception 'VALIDATION: below_minimum';
    end if;
    select count(*) into low from rate_calendar rc
    where rc.category_id = c.id and rc.night >= fn_branch_today(c.branch_id)
      and (rc.price_halalas < c.min_nightly_halalas or (c.price_mode = 'by_channel' and rc.platform_price_halalas < c.min_nightly_halalas));
    if low > 0 then raise exception 'VALIDATION: calendar_below_minimum'; end if;
  end if;
  if v_id is not null then
    perform fn_audit_change(c.branch_id, 'room_category.updated', 'room_category', c.id, before, to_jsonb(c) || jsonb_build_object('stays_over_capacity', affected));
  end if;
  return jsonb_build_object('ok', true, 'id', c.id, 'version', c.version, 'stays_over_capacity', affected);
end $function$;
grant execute on function public.fn_admin_upsert_room_category(jsonb) to authenticated;

-- ---------------------------------------------------------------- archive scope pre-read (0132 body + key; the individual
-- page-edit permission line is 0132's, verbatim and BEFORE any lock)
CREATE OR REPLACE FUNCTION public.fn_admin_archive_definition(p_entity text, p_id uuid, p_reason text, p_archive boolean DEFAULT true)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_branch uuid; v_table text; before jsonb; after jsonb; open_count int := 0;
begin
  perform fn_require_definition_page(fn_definition_entity_page(p_entity), 'edit');   -- CANDIDATE: archive AND restore = entity page Edit (user reply 2026-11-25 06:09:21-22, see line 2); hard delete stays Delete; branch keeps the owner-only line below
  if p_archive and coalesce(trim(p_reason),'') = '' then raise exception 'VALIDATION: reason'; end if;
  v_table := case p_entity when 'branch' then 'branches' when 'block' then 'blocks' when 'floor' then 'floors' when 'room_category' then 'room_categories'
                           when 'room' then 'rooms' when 'facility' then 'facilities' when 'task_type' then 'task_types' when 'service' then 'service_definitions' end;
  if v_table is null then raise exception 'VALIDATION: entity'; end if;
  execute format('select %s from %I t where id = $1', case when p_entity = 'branch' then 'id' else 'branch_id' end, v_table) into v_branch using p_id;
  if v_branch is null then raise exception 'NOT_FOUND'; end if;
  perform fn_require_branch(v_branch);
  if p_entity = 'branch' then perform fn_require_role('owner'); end if;
  -- a unit-type or branch scope change queues behind the season apply instead of racing its plan snapshot
  if p_entity in ('room_category','branch') then
    perform pg_advisory_xact_lock(hashtextextended('rate_write:' || v_branch::text, 9902));
  end if;
  execute format('select to_jsonb(t) from %I t where id = $1 for update', v_table) into before using p_id;
  if before is null then raise exception 'NOT_FOUND'; end if;
  -- the scope read above is unlocked: if the row moved to another branch before the locked re-select,
  -- the key and the authorization we hold are for the wrong branch — refuse, never re-key under the row lock
  if (case when p_entity = 'branch' then (before->>'id')::uuid else (before->>'branch_id')::uuid end) is distinct from v_branch then
    raise exception 'VERSION_CONFLICT: record changed by another user' using errcode = '40001';
  end if;

  if p_archive then
    -- open commitments block archiving (G17)
    if p_entity = 'room' then
      if fn_room_guest_in_house(p_id) then raise exception 'ROOM_HAS_GUEST: a guest is in house'; end if;
      select count(*) into open_count from reservation_allocations a join reservations r on r.id = a.reservation_id
        where a.room_id = p_id and a.status = 'active' and r.status in ('confirmed','checked_in','pending_verification') and a.to_date > fn_branch_today(v_branch);
    elsif p_entity = 'facility' then
      select count(*) into open_count from housekeeping_tasks where facility_id = p_id and status in ('pending','in_progress');
    elsif p_entity = 'task_type' then
      select count(*) into open_count from housekeeping_tasks where task_type_id = p_id and status in ('pending','in_progress');
    elsif p_entity in ('block','floor') then
      execute format('select count(*) from rooms where %I = $1 and archived_at is null', case p_entity when 'block' then 'block_id' else 'floor_id' end) into open_count using p_id;
    elsif p_entity = 'room_category' then
      -- the type's row is locked above; a booking on it waits for this (trg_reservation_category_guard), so the count is final
      select count(*) into open_count from rooms where category_id = p_id and archived_at is null;
      open_count := open_count + (select count(*) from reservations where room_category_id = p_id and status in ('confirmed','checked_in','pending_verification')
                                                                    and check_out > fn_branch_today(v_branch));
    elsif p_entity = 'branch' then
      select count(*) into open_count from reservations where branch_id = p_id and status in ('confirmed','checked_in','pending_verification') and check_out > fn_branch_today(p_id);
      if (select count(*) from branches where organization_id = fn_user_org_id() and archived_at is null and is_active) <= 1 then raise exception 'LAST_ACTIVE_BRANCH'; end if;
    end if;
    if open_count > 0 then raise exception 'HAS_OPEN_COMMITMENTS: %', open_count; end if;
    execute format('update %I set archived_at = now(), archived_by = $2, archive_reason = $3, is_active = false, version = version + 1, updated_at = now() where id = $1 returning to_jsonb(%I)', v_table, v_table)
      into after using p_id, fn_staff_id(), p_reason;
    if p_entity = 'room' then update rooms set status = 'out_of_service' where id = p_id; end if;
  else
    execute format('update %I set archived_at = null, archived_by = null, archive_reason = null, is_active = true, version = version + 1, updated_at = now() where id = $1 returning to_jsonb(%I)', v_table, v_table)
      into after using p_id;
    if p_entity = 'room' then update rooms set status = 'available' where id = p_id and status = 'out_of_service'; end if;
  end if;
  perform fn_audit_change(v_branch, p_entity || case when p_archive then '.archived' else '.restored' end, p_entity, p_id, before, after, p_reason);
  return jsonb_build_object('ok', true);
end $function$;
