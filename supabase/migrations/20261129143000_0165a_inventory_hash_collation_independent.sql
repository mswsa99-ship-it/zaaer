-- 0165a: the inventory comparison of 0165 no longer depends on the database collation.
-- Both hashes ordered the (table, column) pairs with the database's default collation; information_schema names use the
-- "C" collation while the recorded inventory is text, so on a database whose default collation is not C (libc en_US.UTF-8,
-- the Supabase and Docker default) the two orderings differed, the hashes differed, and every alert read as unverified.
-- Fix: order both by COLLATE "C". Same keys, same tables; only the ordering rule is pinned. Additive, no data touched.
create or replace function fn_platform_activity_live_inventory_hash() returns text
language sql stable security definer set search_path = public as $$
  select md5(coalesce(string_agg(t.table_name || '.' || c.column_name, ',' order by t.table_name collate "C", c.column_name collate "C"), ''))
  from (select distinct table_name from information_schema.columns
        where table_schema = 'public' and column_name = 'organization_id') t
  join information_schema.columns c
    on c.table_schema = 'public' and c.table_name = t.table_name
   and c.column_name in ('created_at','updated_at','received_at','last_at','last_run_at')
$$;
create or replace function fn_platform_activity_recorded_inventory_hash() returns text
language sql stable security definer set search_path = public as $$
  select md5(coalesce(string_agg(table_name || '.' || column_name, ',' order by table_name collate "C", column_name collate "C"), ''))
  from platform_activity_inventory
$$;
revoke all on function fn_platform_activity_live_inventory_hash() from public, anon, authenticated;
revoke all on function fn_platform_activity_recorded_inventory_hash() from public, anon, authenticated;

-- Same migration: the refresh function emptied its two temporary tables with an unqualified DELETE, which PostgREST rejects on the live API
-- ("DELETE requires a WHERE clause"). Only those two statements change (where true); the body is otherwise identical.
create or replace function fn_platform_activity_refresh(p_force boolean default false) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare
  v_meta platform_activity_meta%rowtype;
  v_coverage text;
  v_org record;
  v_pair record;
  v_cutoff timestamptz := now() - interval '48 hours';
  v_hit boolean;
  v_recent boolean;
  v_max timestamptz;
  v_m timestamptz;
  v_unresolved text[];
  v_login timestamptz;
  v_action timestamptz;
  v_data_computed boolean;
  v_has_data boolean;
  v_unprobed text[];
  v_t0 timestamptz := clock_timestamp();  -- wall-time budget start (orgs are processed stalest-first, the rest wait for the next refresh)
  v_est bigint;
  v_big constant bigint := 200000;  -- estimated rows above which a table is not swept without a companion index
begin
  perform fn_require_platform_operator();
  select * into v_meta from platform_activity_meta where singleton for update;
  if not p_force and v_meta.refreshed_at is not null and v_meta.refreshed_at > now() - interval '10 minutes' then
    return jsonb_build_object('ran', false, 'refreshed_at', v_meta.refreshed_at);
  end if;
  v_coverage := case when fn_platform_activity_live_inventory_hash() = fn_platform_activity_recorded_inventory_hash()
                     then 'complete' else 'unknown' end;

  create temporary table if not exists _plat_login(organization_id uuid primary key, max_at timestamptz) on commit drop;
  delete from _plat_login where true;
  insert into _plat_login
    select sp.organization_id, max(u.last_sign_in_at)
    from staff_profiles sp join auth.users u on u.id = sp.auth_user_id group by 1;

  create temporary table if not exists _plat_audit(organization_id uuid primary key, max_at timestamptz) on commit drop;
  delete from _plat_audit where true;
  insert into _plat_audit
    select organization_id, max(created_at) from audit_events
    where actor_id is not null group by 1;

  -- stalest-first: never-computed orgs first, then oldest computation (fairness + crash recovery)
  for v_org in select o.id from organizations o
               left join platform_activity_snapshots s on s.organization_id = o.id
               order by s.computed_at asc nulls first loop
    exit when clock_timestamp() - v_t0 > interval '3 seconds';
    v_login := (select max_at from _plat_login where organization_id = v_org.id);
    v_action := (select max_at from _plat_audit where organization_id = v_org.id);

    -- class 3 staff data: recent-window probe, early exit on first hit (fast path for active orgs)
    v_recent := false; v_max := null; v_data_computed := false; v_unprobed := '{}';
    -- TWO-PHASE SKIP: fresh login or staff audited action settles the verdict; the data sweep
    -- cannot change it (data activity can only make the account more active), so it is skipped.
    -- null-safe: no-audit-row orgs (v_action null) must NOT take the skip path
    if not coalesce(v_login > v_cutoff, false) and not coalesce(v_action > v_cutoff, false) then
    for v_pair in select table_name, column_name from platform_activity_inventory where included loop
      continue when to_regclass('public.' || v_pair.table_name) is null;
      v_est := coalesce((select c.reltuples from pg_class c where c.oid = to_regclass('public.' || v_pair.table_name)), -1);
      if v_est < 0 then  -- never analyzed: unknown stats are NOT assumed small; bounded exact count (stops at v_big+1)
        execute format('select count(*) from (select 1 from %I limit %s) q', v_pair.table_name, v_big + 1) into v_est;
      end if;
      if v_est > v_big then
        v_unprobed := v_unprobed || ('large_table_not_probed:' || v_pair.table_name || '.' || v_pair.column_name);
        continue;
      end if;
      execute format('select exists(select 1 from %I where organization_id = $1 and %I > $2)',
                     v_pair.table_name, v_pair.column_name)
        into v_hit using v_org.id, v_cutoff;
      if v_hit then v_recent := true; exit; end if;
    end loop;
    -- silent path only: exact max for the dashboard's last-activity display
    if not v_recent then
      for v_pair in select table_name, column_name from platform_activity_inventory where included loop
        continue when to_regclass('public.' || v_pair.table_name) is null;
        v_est := coalesce((select c.reltuples from pg_class c where c.oid = to_regclass('public.' || v_pair.table_name)), -1);
      if v_est < 0 then  -- never analyzed: unknown stats are NOT assumed small; bounded exact count (stops at v_big+1)
        execute format('select count(*) from (select 1 from %I limit %s) q', v_pair.table_name, v_big + 1) into v_est;
      end if;
      if v_est > v_big then continue; end if;
        execute format('select max(%I) from %I where organization_id = $1', v_pair.column_name, v_pair.table_name)
          into v_m using v_org.id;
        v_max := greatest(v_max, v_m);
      end loop;
      v_data_computed := true;
    end if;
      v_has_data := (v_recent or v_max is not null or v_action is not null);
    else
      -- phase-1 skip path: one cheap indexed existence probe. The org-creation branch seed
      -- counts as data (inventory note), so branches existence = has_data for a skipped pass.
      select exists(select 1 from branches where organization_id = v_org.id) into v_has_data;
      v_has_data := v_has_data or v_action is not null;
    end if;  -- end two-phase skip

    -- unresolved-writer pairs gate the definitive true; probe them only when no staff signal is recent
    v_unresolved := '{}';
    -- null-safe (v3 fix, also closes a frozen-v2 hole): an org with NO audit rows has
    -- v_action null; without coalesce this whole condition is NULL and the unresolved gate
    -- is skipped, allowing a definitive true while mixed/unproven activity exists.
    if not v_recent and not coalesce(v_login > v_cutoff, false) and not coalesce(v_action > v_cutoff, false) then
      v_unresolved := v_unprobed;  -- large tables skipped above make the verdict unknown, never a false alarm
      for v_pair in select table_name, column_name from platform_activity_inventory
                    where writer_class in ('mixed','unproven') loop
        continue when to_regclass('public.' || v_pair.table_name) is null;
        execute format('select exists(select 1 from %I where organization_id = $1 and %I > $2)',
                       v_pair.table_name, v_pair.column_name)
          into v_hit using v_org.id, v_cutoff;
        if v_hit then
          v_unresolved := v_unresolved || (v_pair.table_name || '.' || v_pair.column_name);
          exit when cardinality(v_unresolved) >= 3;
        end if;
      end loop;
    end if;

    insert into platform_activity_snapshots(
      organization_id, last_login_at, last_staff_action_at, last_staff_data_at,
      last_staff_data_computed_at, staff_data_within_window, unresolved_recent, has_data, coverage, computed_at)
    values (v_org.id, v_login, v_action, v_max,
            case when v_data_computed then now() end, v_recent, v_unresolved,
            v_has_data, v_coverage, now())
    on conflict (organization_id) do update set
      last_login_at = excluded.last_login_at,
      last_staff_action_at = excluded.last_staff_action_at,
      -- data max + its as-of move only when this pass actually recomputed them; otherwise retained
      last_staff_data_at = case when excluded.last_staff_data_computed_at is not null
                                then excluded.last_staff_data_at
                                else platform_activity_snapshots.last_staff_data_at end,
      last_staff_data_computed_at = coalesce(excluded.last_staff_data_computed_at,
                                             platform_activity_snapshots.last_staff_data_computed_at),
      -- probed this pass (hit, or exact silent-path miss) -> new value; skipped pass -> retained
      staff_data_within_window = case when excluded.last_staff_data_computed_at is not null
                                           or excluded.staff_data_within_window
                                      then excluded.staff_data_within_window
                                      else coalesce(platform_activity_snapshots.staff_data_within_window, false) end,
      unresolved_recent = excluded.unresolved_recent,
      -- has_data never regresses on a skipped pass
      has_data = (excluded.has_data or platform_activity_snapshots.has_data),
      coverage = excluded.coverage,
      computed_at = excluded.computed_at;
  end loop;
  update platform_activity_meta set refreshed_at = now() where singleton;
  return jsonb_build_object('ran', true, 'refreshed_at', now(), 'coverage', v_coverage,
                            'organizations', (select count(*) from platform_activity_snapshots));
end $$;
revoke all on function fn_platform_activity_refresh(boolean) from public, anon;
grant execute on function fn_platform_activity_refresh(boolean) to authenticated;
