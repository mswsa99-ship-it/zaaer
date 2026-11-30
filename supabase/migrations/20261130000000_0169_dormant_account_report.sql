-- 0169 dormant-account report (30-day rule + 10-step completion + >10% alert-only).
-- REVISED to the user's 30 Nov 06:14:03 decision (original on the phone channel; this comment is not authority): the system only ALERTS periodically; the
-- platform operator reviews and decides; any deletion is the operator's own act. The verdict 'deletion_candidate' of the earlier recovered draft is replaced by
-- 'dormant_review_alert'. Protected-activity exclusions (reservations, financial, activity) remain: they decide what is shown for review, they are not the operator's decision.
-- ALERT ONLY: this migration creates ONE reporting function. It has no DELETE or other write on business data, no scheduler, no trigger, no pg_cron, no edge job.
-- Nothing here deletes, suspends, notifies or arms anything. The operator reviews and decides; any deletion is the operator's own act, outside this code.
--
-- User-approved rule (verbatim originals, phone channel, author=user, recovered 2026-11-29/30):
--   11-24 10:26:06 wamid.HBgMOTY2NTQxOTk3Nzk5FQIAEhggQUNCMDg1MDZDNkQ4Qjk4NDg2RDdEMkE1QUEzNzAyNEYA
--     dormant = registered without any data entry, OR completion share not exceeding 10%;
--     30 days then deleted (internal rule). The opening "لا" rejected the agent's prior framing
--     that creating a hotel alone protects the account ("automatic from the system").
--   11-24 10:27:01 (agent proposal) + 10:28:02 "نعم" wamid...QUMwMzNCNTBCRUVDMDBGQTZDRDk0MUVDMjZBRDkwODEA
--     approved: 10 steps x 10% = (1) hotel creation (2) active branch (3) unit type (4) unit
--     (5) policy (6) facility (7) task type (8) service or product (9) pricing/availability setup
--     (10) staff invite; arithmetic stated: zero steps = 0%, hotel only = 10%; rule: <=10% + 30 days
--     dormant = deleted; ALWAYS EXCLUDED: invited staff, the operator, OLD ACCOUNTS, and any account
--     with reservations or financial data or actual activity. Approval included deleting an EMPTY hotel.
--   11-24 11:17:37 wamid...QUNBRUNCMkNGQTNBNzE0NjIxMTg3RDczMTBDREY5OEYA
--     base rule: 30 days without login or any action = deleted, whatever the account type.
--   11-24 11:18:39 wamid...QUNFRDZBN0E2NjQ5NzA0RTdCRDU4Q0M5OEUxMTRFQ0QA
--     accounts over 10% of required content are NOT deleted; alert only. (48h alert = 0165.)
--   11-24 11:20:14 wamid...QUM1MTcxODA3RTk5MjRERUEwNDZGMjQyM0RGNEM1MzAA
--     the 30-day counter restarts on every data creation or login; alerts are for operator outreach.
--
-- IMPLEMENTATION-MAPPING POINTS (technical readings of the originals, shown to the operator as alert evidence; they decide nothing automatically):
--   M1 seed branch: registration (0098) creates the first branch in the SAME transaction as the
--     organization. Step 2 "active branch" is therefore mapped to a branch whose created_at is
--     strictly later than the organization's (a branch added after registration). Counting the
--     registration branch would contradict the approved "hotel only = 10%".
--   M2 "old accounts" exemption: the approval never defines the boundary and no original does.
--     It is an operator-supplied input (p_old_boundary), never a hardcoded date: without it every
--     account's old-status is UNKNOWN and is displayed as unknown (the alert is still shown for the operator's review; no automatic exemption).
--     A boundary is only an optional operator display input.
--   M6 scope conflict (OPEN, not resolved here): 11-24 11:17:37 says "any account, individual or
--     otherwise, inactive for 30 days"; the approved 10:27:01 list exempts old accounts and other
--     categories. How these interact is unresolved in the originals; the ledger owner is
--     recovering the full context before any user question.
--   M3 "actual activity" exemption: any staff-class inventory row (0165's platform_activity_inventory,
--     included=true) with a timestamp strictly later than org creation (same-transaction seeds excluded).
--   M4 account level: the report is per-organization; the deletable account is the OWNER's auth
--     account. Invited staff (role<>'owner') are structurally never listed, and a <=10% org has none
--     by construction (inviting staff is step 10). Operators can never be owners (0098 PLATFORM_ACCOUNT).
--   M5 financial exemption probes carry organization_id: invoices, financial_vouchers,
--     expense_vouchers, journal_entries. payment_transactions has no organization_id; a payment
--     implies a reservation, which is its own exemption.
--
-- No new tables: hotel-exit catalog (0107, dynamic from pg_class), tenancy.json and write-set are
-- all unaffected. Three-state honesty: any missing/unprobeable table makes affected verdicts
-- 'unknown:...', never a review alert on partial evidence. Operator-only like 0165.

-- Re-apply guard: the pre-parameter draft signature is dropped (it never shipped).
drop function if exists fn_platform_dormancy_report();
drop function if exists fn_platform_dormancy_report(timestamptz);
-- p_as_of defaults to now(): time-based verdicts are testable deterministically and an operator can
-- preview the rule as of a future date. p_old_boundary defaults to null: the old-account boundary is
-- not defined by any original (M2); null keeps the status 'unknown' and invents no cutoff. The report writes no business data.
create or replace function fn_platform_dormancy_report(p_as_of timestamptz default now(), p_old_boundary timestamptz default null) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare
  v_org record;
  v_c30 timestamptz := p_as_of - interval '30 days';
  v_old_status text;  -- M2: unknown without an operator-supplied boundary (displayed as unknown)
  v_big constant bigint := 200000;   -- same guard as 0165: bigger estimates are not swept unindexed
  v_login timestamptz;
  v_data_recent boolean;
  v_data_max timestamptz;
  v_data_computed boolean;
  v_skipped boolean;
  v_unknown text[];
  v_steps jsonb;
  v_pct int;
  v_step record;
  v_pair record;
  v_hit boolean;
  v_m timestamptz;
  v_tbl text;
  v_est bigint;
  v_res boolean;
  v_fin boolean;
  v_act boolean;
  v_counter timestamptz;
  v_basis text;
  v_verdict text;
  v_reasons text[];
  v_owner record;
  v_invited int;
  v_out jsonb;
begin
  perform fn_require_platform_operator();

  -- Global drift gate: every table this report probes must exist, or no verdict is issued.
  v_unknown := '{}';
  foreach v_tbl in array array['branches','room_categories','rooms','property_policies','facilities',
    'task_types','service_definitions','products','rate_calendar','rate_restrictions','season_rules',
    'staff_profiles','reservations','invoices','financial_vouchers','expense_vouchers',
    'journal_entries','platform_activity_inventory'] loop
    if to_regclass('public.' || v_tbl) is null then
      v_unknown := v_unknown || ('missing_table:' || v_tbl);
    end if;
  end loop;

  v_out := '[]'::jsonb;
  for v_org in select o.id, o.name_ar, o.guest_slug, o.created_at, o.exited_at
               from organizations o order by o.created_at loop
    v_steps := '{}'::jsonb; v_pct := null; v_reasons := '{}'; v_skipped := false;
    v_login := null; v_data_recent := false; v_data_max := null; v_data_computed := false;
    v_res := null; v_fin := null; v_act := null; v_counter := null; v_basis := null;

    -- Prefer the real registered owner (active, auth-linked); older placeholder or inactive
    -- owner rows are never treated as the account identity.
    select s.id, s.email, s.auth_user_id into v_owner from staff_profiles s
     where s.organization_id = v_org.id and s.role = 'owner'
     order by (s.auth_user_id is not null and s.is_active) desc, s.created_at limit 1;
    select count(*) into v_invited from staff_profiles s
     where s.organization_id = v_org.id and s.role <> 'owner';

    if cardinality(v_unknown) > 0 then
      v_verdict := 'unknown:' || array_to_string(v_unknown, ', ');
    else
      -- the approved ten steps, each 10% (existence probes; M1 for step 2)
      v_steps := jsonb_build_object('s01_hotel_created', true);
      for v_step in
        select * from (values
          ('s02_active_branch',      'branches',            'created_at > $1'),
          ('s03_unit_type',          'room_categories',     null),
          ('s04_unit',               'rooms',               null),
          ('s05_policy',             'property_policies',   null),
          ('s06_facility',           'facilities',          null),
          ('s07_task_type',          'task_types',          null),
          ('s08_service_or_product', 'service_definitions', null),
          ('s09_pricing_availability','rate_calendar',      null),
          ('s10_staff_invite',       'staff_profiles',      'role <> ''owner''')
        ) as t(name, tbl, extra) loop
        if v_step.extra is null then
          execute format('select exists(select 1 from %I where organization_id = $1)', v_step.tbl)
            into v_hit using v_org.id;
        elsif v_step.name = 's02_active_branch' then
          execute format('select exists(select 1 from %I where organization_id = $1 and created_at > $2 and is_active and archived_at is null)', v_step.tbl)
            into v_hit using v_org.id, v_org.created_at;
        else
          execute format('select exists(select 1 from %I where organization_id = $1 and %s)', v_step.tbl, v_step.extra)
            into v_hit using v_org.id;
        end if;
        v_steps := v_steps || jsonb_build_object(v_step.name, v_hit);
      end loop;
      -- s08 alternative: products; s09 alternatives: rate_restrictions / season_rules
      if not (v_steps->>'s08_service_or_product')::boolean then
        select exists(select 1 from products where organization_id = v_org.id) into v_hit;
        if v_hit then v_steps := jsonb_set(v_steps, '{s08_service_or_product}', 'true'); end if;
      end if;
      if not (v_steps->>'s09_pricing_availability')::boolean then
        select exists(select 1 from rate_restrictions where organization_id = v_org.id)
             or exists(select 1 from season_rules where organization_id = v_org.id) into v_hit;
        if v_hit then v_steps := jsonb_set(v_steps, '{s09_pricing_availability}', 'true'); end if;
      end if;
      select coalesce(sum(case when value::boolean then 10 else 0 end), 0) into v_pct
        from jsonb_each_text(v_steps);

      -- counter signals: login (exact) + staff data creation (window probe, 0165 inventory)
      select max(u.last_sign_in_at) into v_login
        from staff_profiles sp join auth.users u on u.id = sp.auth_user_id
       where sp.organization_id = v_org.id;
      for v_pair in select table_name, column_name from platform_activity_inventory where included loop
        v_est := coalesce((select c.reltuples from pg_class c
                            where c.oid = to_regclass('public.' || v_pair.table_name)), -1);
        if v_est < 0 then
          execute format('select count(*) from (select 1 from %I limit %s) q', v_pair.table_name, v_big + 1) into v_est;
        end if;
        if v_est > v_big then v_skipped := true; continue; end if;
        execute format('select exists(select 1 from %I where organization_id = $1 and %I > $2)',
                       v_pair.table_name, v_pair.column_name)
          into v_hit using v_org.id, v_c30;
        if v_hit then v_data_recent := true; exit; end if;
      end loop;
      -- exact data max only on the silent path (display + counter), same two-phase shape as 0165
      if not v_data_recent and not v_skipped then
        for v_pair in select table_name, column_name from platform_activity_inventory where included loop
          v_est := coalesce((select c.reltuples from pg_class c
                              where c.oid = to_regclass('public.' || v_pair.table_name)), -1);
          if v_est < 0 then
            execute format('select count(*) from (select 1 from %I limit %s) q', v_pair.table_name, v_big + 1) into v_est;
          end if;
          if v_est > v_big then v_skipped := true; continue; end if;
          execute format('select max(%I) from %I where organization_id = $1', v_pair.column_name, v_pair.table_name)
            into v_m using v_org.id;
          v_data_max := greatest(v_data_max, v_m);
        end loop;
        v_data_computed := not v_skipped;
      end if;
      v_counter := greatest(v_org.created_at, v_login, v_data_max);
      v_basis := case when v_counter = v_org.created_at then 'registration'
                      when v_counter = v_login then 'login'
                      when v_counter = v_data_max and v_data_max is not null then 'data_creation'
                      when v_data_recent and not v_data_computed then 'data_within_30d_exact_uncomputed'
                      else 'registration' end;

      -- approved exemptions (M3/M5)
      select exists(select 1 from reservations where organization_id = v_org.id) into v_res;
      select exists(select 1 from invoices where organization_id = v_org.id)
          or exists(select 1 from financial_vouchers where organization_id = v_org.id)
          or exists(select 1 from expense_vouchers where organization_id = v_org.id)
          or exists(select 1 from journal_entries where organization_id = v_org.id) into v_fin;
      v_act := false;
      for v_pair in select table_name, column_name from platform_activity_inventory where included loop
        v_est := coalesce((select c.reltuples from pg_class c
                            where c.oid = to_regclass('public.' || v_pair.table_name)), -1);
        if v_est < 0 then
          execute format('select count(*) from (select 1 from %I limit %s) q', v_pair.table_name, v_big + 1) into v_est;
        end if;
        if v_est > v_big then v_skipped := true; continue; end if;
        execute format('select exists(select 1 from %I where organization_id = $1 and %I > $2)',
                       v_pair.table_name, v_pair.column_name)
          into v_hit using v_org.id, v_org.created_at;
        if v_hit then v_act := true; exit; end if;
      end loop;

      -- M2 resolution: no boundary supplied -> status stays unknown (still shown for operator review).
      if p_old_boundary is null then v_old_status := 'unknown';
      elsif v_org.created_at < p_old_boundary then v_old_status := 'old';
      else v_old_status := 'not_old'; end if;

      -- verdict, precedence order per the approved rule
      if v_org.exited_at is not null then
        v_verdict := 'excluded_exited'; v_reasons := array['hotel already exited (2.12 flow)'];
      elsif v_old_status = 'old' then
        v_verdict := 'exempt_old_account'; v_reasons := array['account predates the operator-supplied old-account boundary (M2, operator-supplied display boundary)'];
      elsif v_skipped then
        v_verdict := 'unknown:large_table_not_probed'; v_reasons := array['estimated >200k rows without companion index'];
      elsif v_counter is not null and v_counter > v_c30 then
        v_verdict := 'active_within_30d'; v_reasons := array['counter reset by ' || v_basis];
      elsif v_data_recent then
        v_verdict := 'active_within_30d'; v_reasons := array['staff data creation within 30 days'];
      elsif v_org.created_at > v_c30 then
        v_verdict := 'active_within_30d'; v_reasons := array['registered less than 30 days ago'];
      elsif v_res then
        v_verdict := 'exempt_reservations'; v_reasons := array['approved exclusion: any reservations'];
      elsif v_fin then
        v_verdict := 'exempt_financial'; v_reasons := array['approved exclusion: any financial data'];
      elsif v_pct > 10 then
        v_verdict := 'alert_only_over_10pct'; v_reasons := array['over 10% of required content: never deleted, alert only'];
      elsif v_act then
        v_verdict := 'exempt_activity'; v_reasons := array['approved exclusion: actual activity after registration (M3)'];
      else
        -- 06:14:03 decision: the system only ALERTS; the platform operator reviews and decides, and executes any deletion. Nothing here deletes.
        v_verdict := 'dormant_review_alert';
        v_reasons := array['completion <=10%', 'no login or data creation for 30 days',
                           'none of the protected-activity exclusions apply',
                           'ALERT ONLY: the operator decides; this function deletes nothing'
                           || case when v_old_status = 'unknown' then ' (old-account boundary not supplied: shown for review, not an exemption decision)' else '' end];
      end if;
    end if;

    v_out := v_out || jsonb_build_object(
      'id', v_org.id, 'name_ar', v_org.name_ar, 'slug', v_org.guest_slug,
      'org_created_at', v_org.created_at, 'old_account_status', v_old_status,
      'owner_email', v_owner.email, 'owner_auth_user_id', v_owner.auth_user_id,
      'invited_staff_count', v_invited,
      'steps', v_steps, 'completion_pct', v_pct,
      'last_login_at', v_login,
      'data_within_30d', v_data_recent,
      'last_data_at', v_data_max, 'last_data_computed', v_data_computed,
      'counter_start', v_counter, 'counter_basis', v_basis,
      'has_reservations', v_res, 'has_financial', v_fin, 'has_staff_activity_ever', v_act,
      'verdict', v_verdict, 'verdict_reasons', to_jsonb(v_reasons));
  end loop;
  return v_out;
end $$;
revoke all on function fn_platform_dormancy_report(timestamptz, timestamptz) from public, anon;
grant execute on function fn_platform_dormancy_report(timestamptz, timestamptz) to authenticated;
