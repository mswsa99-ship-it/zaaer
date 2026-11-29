-- 0165 (renumbered from the unnumbered v3 draft; 0162 stays unused because 0163/0164 are already applied). ALERT ONLY: no deletion of business data. Refresh writes ONLY its own three platform_activity_* bookkeeping tables, and is triggered by the operator dashboard reads (disclosed: the read-style RPCs write an internal cache).
-- DRAFT v3 / inactive-account 48-hour operator-dashboard alert (ALERT ONLY). UNNUMBERED: no migration
-- number reserved; central assigns on integration (0162 remains reserved for the inactivity work).
-- v3 = frozen v2 (main 2026-11-29 09:04/09:08) + the agreed structural refresh changes ONLY:
--   A) TWO-PHASE VERDICT: a fresh login or staff audited action settles the verdict alone and the
--      92-pair data sweep is skipped. Exact equivalence: data activity can only make an account
--      MORE active, so a phase-1-active org's verdict cannot change by probing data. The exact
--      data max is simply not recomputed that pass; the last computed value is retained WITH its
--      as-of timestamp (last_staff_data_computed_at) so the dashboard never shows a silent lie.
--   B) STALEST-FIRST ordering: never-computed orgs first, then oldest computed_at (fairness,
--      crash recovery; central flaw list 2026-11-29 11:22 items 1/5).
--   C) has_data is monotone-retained across passes (once true, kept true) so a phase-1 skip can
--      never regress a known-true has_data to false; on the skip path it is answered by one
--      cheap branches-existence probe (org-creation seed = data per the inventory).
--   D) NULL-SAFETY FIX (also present in the frozen v2): an org with NO audit rows has
--      v_action null; v2's unresolved-gate condition is then NULL and the gate is skipped,
--      allowing a definitive TRUE while mixed/unproven activity exists (fail-open). v3
--      coalesces both gate conditions. Live relevance: audit_events is near-empty on the
--      current live DB (central 11:21: 82 rows), so most live orgs would hit the v2 hole.
-- Measured basis (synthetic 3.1M-reservation fixture, evidence bundle v3a 2026-11-29):
--   phase-1 global aggregates 1.4ms + 0.6ms fleet-wide; silent-org 92-pair sweep with the 4
--   companion indexes 23.6ms; real-silent largest-org updated_at miss 141ms via org prefix.
--   WITHOUT the companion indexes a large silent org's full sweep measured 14.2s cold, which
--   exceeds the LIVE authenticated statement_timeout of 8s (central, 11:21) and would roll back.
-- COMPANION (not in this file): central's DRAFT_activity_probe_indexes-UNNUMBERED.sql — four
--   (organization_id, created_at) indexes on reservations / reservation_charges /
--   reservation_nights / reservation_allocations; reservations.updated_at intentionally left
--   unindexed (141ms worst measured; an updated_at index would stop HOT updates). Deploy and
--   authority path for the indexes are central's/user's call; this file's semantics do not
--   depend on them, only its large-org latency does. reservations.updated_at remains an
--   INCLUDED pair: creation OR update both count (dropping updates is a user-rule question,
--   not an optimization — a 48h edit-only hotel would otherwise be falsely flagged).
-- Verdict display semantics: the JSON exposes last_login_at / last_staff_action_at /
--   last_staff_data_at separately, each truthful; last_staff_data_at is valid as of
--   last_staff_data_computed_at (NULL = never computed exactly). The aggregate
--   last_activity_at in fn_platform_hotels is greatest() of the three and can be OLDER than a
--   newer unprobed data write on the phase-1-active path — by design, and provably harmless to
--   the verdict. Equivalence cases for this behavior are in DRAFT_platform_inactivity_alerts_v3_tests.sql.
-- User rule (2026-11-24, verbatim originals, verified author=user on the phone channel):
--   11:18:39 wamid.HBgMOTY2NTQxOTk3Nzk5FQIAEhggQUNFRDZBN0E2NjQ5NzA0RTdCRDU4Q0M5OEUxMTRFQ0QA:
--   any platform (hotel account) that HAS data but sees no interaction for 48 hours gets an alert
--   on the platform-operator dashboard (outreach to neglected accounts).
--   11:20:14 wamid.HBgMOTY2NTQxOTk3Nzk5FQIAEhggQUM1MTcxODA3RTk5MjRERUEwNDZGMjQyM0RGNEM1MzAA:
--   the inactivity counter resets on every data creation or login.
--   11:17:37 wamid.HBgMOTY2NTQxOTk3Nzk5FQIAEhggQUNBRUNCMkNGQTNBNzE0NjIxMTg3RDczMTBDREY5OEYA:
--   the 30-day automatic deletion rule is NOT implemented here (destructive; separate authority review).
-- Scope: alert-only, per-ORGANIZATION aggregation (a hotel account = its organization; staff logins,
-- staff audited actions and staff-created data aggregate into it). No deletion, no 10% weighting
-- (denominator «محتوى الموقع المطلوب» remains an open spec gap and is not invented here).
--
-- WRITER BOUNDARY (main 2026-11-29 09:08, from the writer-reachability review):
-- "activity" = the account's OWN staff. Guest-link traffic and automation never count, and
-- unresolved-authorship activity never yields a definitive inactive verdict.
--   1) login: max(auth.users.last_sign_in_at) over the org's staff accounts (guests are anon; no row)
--   2) staff action: max(audit_events.created_at) where actor_id is not null — guest call sites pass
--      actor null with 'guest_*' action names; staff pass fn_staff_id(); the only null-actor non-guest
--      call site is the one-shot 0017 migration block (automation, correctly excluded). Verified
--      against call sites in migrations 0005/0017/0020/0033/0080/0090.
--   3) staff data creation: recent-window probe over inventory pairs with writer_class='staff'.
-- Inventory writer classes (evidence: static writer-reachability over all migrations — function bodies,
-- role grants, RLS insert policies, call graph; see writer-boundary-review.md):
--   staff    — every insert path is authenticated RLS or a staff-gated definer function
--   guest    — only guest-link (fn_guest_*) / internal automation writers; never counts, never blocks
--   mixed    — both guest and staff writers (e.g. anon RLS insert policies); never counts as activity;
--              recent activity here BLOCKS a definitive true (verdict unknown)
--   unproven — no writer visible in the repo tree (edge/service-role writers); treated like mixed
--   system   — unattended platform/system side effects; excluded from every signal
-- Coverage gate: if the LIVE set of org-scoped activity columns differs from the recorded inventory
-- (schema drift), every org reports coverage 'unknown' and alert_48h is NULL — never a definitive
-- verdict from a partial signal set. alert_48h is three-state: true / false / NULL, always with an
-- explicit alert_reason.
-- Refresh: recomputed at most every 10 minutes when the operator dashboard asks (no pg_cron
-- dependency). Recent-window probes are exists() early-exit per org, so active orgs cost a few
-- indexed probes; exact maxima are computed only on the silent path. (Full-table union maxima over
-- all pairs measured 22.9s on the 3.1M-row fixture — that blocking shape is intentionally removed.)
-- AUTHORITY NOTE: the snapshot/meta bookkeeping writes are authorized-alert bookkeeping per the
-- 48h originals; main 09:08 holds final mutating authority open (not adjudicated by the 0037
-- precedent). No apply, no UI, no push from this lane.

create table if not exists platform_activity_inventory(
  table_name text not null,
  column_name text not null,
  writer_class text not null check (writer_class in ('staff','guest','mixed','unproven','system')),
  included boolean not null default false,   -- included = counted in the staff data-creation signal
  note text not null default '',
  primary key (table_name, column_name)
);
create table if not exists platform_activity_snapshots(
  organization_id uuid primary key references organizations(id) on delete cascade,
  last_login_at timestamptz,
  last_staff_action_at timestamptz,
  last_staff_data_at timestamptz,        -- exact max, computed only when no recent staff data (silent path)
  staff_data_within_window boolean not null default false,  -- fast-path probe result for the 48h window
  last_staff_data_computed_at timestamptz,  -- when last_staff_data_at was last computed exactly (NULL = never)
  unresolved_recent text[] not null default '{}',           -- mixed/unproven pairs with recent activity (max 3)
  has_data boolean not null default false,
  coverage text not null default 'unknown',
  computed_at timestamptz not null default now()
);
create table if not exists platform_activity_meta(
  singleton boolean primary key default true check (singleton),
  refreshed_at timestamptz
);
alter table platform_activity_inventory enable row level security;
alter table platform_activity_snapshots enable row level security;
alter table platform_activity_meta enable row level security;
revoke all on platform_activity_inventory, platform_activity_snapshots, platform_activity_meta from anon, authenticated;
grant select on platform_activity_inventory, platform_activity_snapshots, platform_activity_meta to service_role;
insert into platform_activity_meta(singleton, refreshed_at) values (true, null) on conflict do nothing;
-- v3 upgrade path when v2 objects already exist:
alter table platform_activity_snapshots add column if not exists last_staff_data_computed_at timestamptz;

delete from platform_activity_inventory;
insert into platform_activity_inventory(table_name, column_name, writer_class, included, note) values
  ('access_delivery_events','created_at','system',false,'side-effect row of a guest/staff action; the causal rows carry their own timestamps'),
  ('access_release_requests','created_at','mixed',false,'guest check-in requests (fn_guest_submit_checkin) and staff actions write here'),
  ('ai_action_proposals','created_at','staff',true,''),
  ('ai_guardrail_events','created_at','system',false,'guardrail log, not account interaction'),
  ('ai_ops_conversations','created_at','unproven',false,'RLS_AUTH in repo; assistant replies may be written by an edge writer not visible in the tree'),
  ('ai_ops_messages','created_at','unproven',false,'same as ai_ops_conversations'),
  ('ai_settings','updated_at','system',false,'staff changes are captured by the class-2 audit signal (fn_admin_update_ai_settings writes ai_settings_updated with a non-null staff actor); the org-creation seed and the guest phone-start flow also touch this table'),
  ('ai_tool_executions','created_at','unproven',false,'no writer visible in repo'),
  ('alert_events','created_at','system',false,'monitor-generated alert rows'),
  ('alert_rules','updated_at','staff',true,'staff-maintained; org-creation seed = account creation activity'),
  ('audit_events','created_at','system',false,'covered by the staff-action signal (actor_id is not null), not the data class'),
  ('backup_runs','created_at','system',false,'unattended backups'),
  ('bank_mail_settings','updated_at','staff',true,''),
  ('bank_matches','created_at','staff',true,''),
  ('bank_messages','received_at','system',false,'unattended bank mail/SMS ingestion'),
  ('bank_movements','created_at','staff',true,''),
  ('bank_parse_rules','updated_at','staff',true,''),
  ('blocks','created_at','staff',true,''),
  ('blocks','updated_at','staff',true,''),
  ('booking_sources','created_at','staff',true,''),
  ('branch_journey_settings','updated_at','staff',true,''),
  ('branch_media','updated_at','staff',true,''),
  ('branch_media_items','created_at','staff',true,''),
  ('branch_media_items','updated_at','staff',true,''),
  ('branch_memberships','created_at','staff',true,''),
  ('branch_payment_settings','updated_at','staff',true,''),
  ('branch_whatsapp_channels','created_at','staff',true,''),
  ('branch_whatsapp_channels','updated_at','staff',true,''),
  ('branches','created_at','staff',true,'org-creation seed = account creation activity'),
  ('branches','updated_at','staff',true,''),
  ('cash_accounts','created_at','staff',true,''),
  ('cash_accounts','updated_at','staff',true,''),
  ('client_errors','created_at','staff',true,'staff app error reports'),
  ('code_rotation_events','created_at','system',false,'automatic key rotation'),
  ('conversation_messages','created_at','mixed',false,'anon insert policy anon_msg_all (guest chat) plus staff WhatsApp replies'),
  ('conversations','created_at','mixed',false,'anon insert policy anon_conv_all (guest chat) plus staff flows'),
  ('data_purge_requests','created_at','staff',true,''),
  ('day_closing_lines','updated_at','staff',true,''),
  ('day_closings','created_at','staff',true,''),
  ('day_closings','updated_at','staff',true,''),
  ('discount_approvals','created_at','staff',true,''),
  ('expense_attachments','created_at','staff',true,''),
  ('expense_categories','created_at','staff',true,''),
  ('expense_categories','updated_at','staff',true,''),
  ('expense_vouchers','created_at','staff',true,''),
  ('facilities','created_at','staff',true,''),
  ('facilities','updated_at','staff',true,''),
  ('finance_control_settings','updated_at','staff',true,''),
  ('finance_refund_approvals','created_at','staff',true,''),
  ('financial_vouchers','created_at','staff',true,''),
  ('floors','created_at','staff',true,''),
  ('floors','updated_at','staff',true,''),
  ('gl_accounts','created_at','staff',true,''),
  ('guest_bans','created_at','staff',true,'fn_guest_ban is a STAFF function (bans a guest); verified via call graph'),
  ('guest_lookup_attempts','created_at','guest',false,'guest link lookups only (fn_guest_lookup family)'),
  ('guest_phone_challenges','created_at','guest',false,'guest phone-verification flow'),
  ('guest_phone_optouts','created_at','guest',false,'guest opt-out flow'),
  ('guest_phone_sessions','created_at','guest',false,'guest phone sessions'),
  ('guest_profiles','created_at','mixed',false,'guest self-service profile plus staff edits'),
  ('guest_profiles','updated_at','mixed',false,'guest self-service profile plus staff edits'),
  ('housekeeping_tasks','created_at','staff',true,''),
  ('housekeeping_tasks','updated_at','staff',true,''),
  ('human_handoff_tickets','created_at','guest',false,'guest-initiated handoffs and AI guardrail only'),
  ('integration_events','created_at','system',false,'unattended integration delivery log'),
  ('inventory_periods','created_at','staff',true,''),
  ('invoices','updated_at','staff',true,''),
  ('journal_entries','created_at','staff',true,''),
  ('journey_messages','created_at','system',false,'automated journey messages (fn_journey_send revoked from all roles)'),
  ('journey_ticks','last_at','system',false,'unattended tick machinery'),
  ('keyboxes','created_at','staff',true,''),
  ('knowledge_entries','created_at','staff',true,''),
  ('knowledge_entries','updated_at','staff',true,''),
  ('maintenance_tickets','created_at','staff',true,''),
  ('monitor_runs','last_run_at','system',false,'unattended monitor machinery'),
  ('notifications','created_at','system',false,'every staff writer of notifications also writes a staff audit row (call-graph verified); guests trigger some via fn_guest_submit'),
  ('payment_transactions','created_at','staff',true,''),
  ('platform_events','created_at','system',false,'platform-operator actions on the account, not the account interacting'),
  ('platform_payouts','created_at','system',false,'platform-side payout records'),
  ('platform_support_grants','created_at','system',false,'platform-operator support grants'),
  ('policy_masters','created_at','staff',true,''),
  ('policy_masters','updated_at','staff',true,''),
  ('pos_settlements','created_at','staff',true,''),
  ('pos_settlements','updated_at','staff',true,''),
  ('product_branches','updated_at','staff',true,''),
  ('product_categories','created_at','staff',true,''),
  ('product_categories','updated_at','staff',true,''),
  ('product_order_lines','created_at','staff',true,''),
  ('product_orders','created_at','staff',true,''),
  ('product_orders','updated_at','staff',true,''),
  ('products','created_at','staff',true,''),
  ('products','updated_at','staff',true,''),
  ('property_policies','created_at','staff',true,''),
  ('property_policies','updated_at','staff',true,''),
  ('rate_calendar','created_at','staff',true,''),
  ('rate_calendar','updated_at','staff',true,''),
  ('rate_restrictions','created_at','staff',true,''),
  ('rate_restrictions','updated_at','staff',true,''),
  ('season_rules','created_at','staff',true,'0163 season templates: written only by staff-gated definer functions (fn_season_save and apply); added at integration because the drift gate caught the new table'),
  ('season_rules','updated_at','staff',true,'same as season_rules.created_at'),
  ('registration_sessions','created_at','guest',false,'guest registration/lookup flow and internal journey automation'),
  ('release_rules','created_at','staff',true,''),
  ('released_slots','updated_at','system',false,'automatic slot-release machinery'),
  ('reservation_allocations','created_at','staff',true,''),
  ('reservation_charges','created_at','staff',true,''),
  ('reservation_guests','created_at','mixed',false,'guest data submission (fn_guest_submit) plus staff reservation creation'),
  ('reservation_nights','created_at','staff',true,''),
  ('reservations','created_at','staff',true,'guests never write reservations directly; the guest link creates a request staff approve'),
  ('reservations','updated_at','staff',true,''),
  ('review_items','created_at','system',false,'monitor-generated review queue rows'),
  ('role_permissions','updated_at','staff',true,''),
  ('room_categories','created_at','staff',true,''),
  ('room_categories','updated_at','staff',true,''),
  ('room_licenses','updated_at','staff',true,''),
  ('rooms','created_at','staff',true,''),
  ('rooms','updated_at','staff',true,''),
  ('service_definitions','created_at','staff',true,''),
  ('service_definitions','updated_at','staff',true,''),
  ('staff_page_access','updated_at','unproven',false,'no writer visible in repo'),
  ('staff_permission_drafts','updated_at','staff',true,''),
  ('staff_profiles','created_at','staff',true,''),
  ('staff_profiles','updated_at','staff',true,''),
  ('staff_saved_views','created_at','staff',true,''),
  ('staff_saved_views','updated_at','staff',true,''),
  ('stay_extension_requests','created_at','staff',true,''),
  ('stay_payment_exceptions','created_at','staff',true,''),
  ('system_settings','updated_at','staff',true,'staff-maintained; org-creation seed = account creation activity'),
  ('task_types','created_at','staff',true,''),
  ('task_types','updated_at','staff',true,''),
  ('whatsapp_inbound_messages','received_at','unproven',false,'edge webhook writer (service role) not visible in repo; content is guest traffic'),
  ('whatsapp_outbox','created_at','system',false,'automated outbound delivery log')
on conflict do nothing;

create or replace function fn_platform_activity_live_inventory_hash() returns text
language sql stable security definer set search_path = public as $$
  select md5(coalesce(string_agg(t.table_name || '.' || c.column_name, ',' order by t.table_name, c.column_name), ''))
  from (select distinct table_name from information_schema.columns
        where table_schema = 'public' and column_name = 'organization_id') t
  join information_schema.columns c
    on c.table_schema = 'public' and c.table_name = t.table_name
   and c.column_name in ('created_at','updated_at','received_at','last_at','last_run_at')
$$;
create or replace function fn_platform_activity_recorded_inventory_hash() returns text
language sql stable security definer set search_path = public as $$
  select md5(coalesce(string_agg(table_name || '.' || column_name, ',' order by table_name, column_name), ''))
  from platform_activity_inventory
$$;
revoke all on function fn_platform_activity_live_inventory_hash() from public, anon, authenticated;
revoke all on function fn_platform_activity_recorded_inventory_hash() from public, anon, authenticated;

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
  delete from _plat_login;
  insert into _plat_login
    select sp.organization_id, max(u.last_sign_in_at)
    from staff_profiles sp join auth.users u on u.id = sp.auth_user_id group by 1;

  create temporary table if not exists _plat_audit(organization_id uuid primary key, max_at timestamptz) on commit drop;
  delete from _plat_audit;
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

-- The operator-dashboard alert list. alert_48h is three-state with an explicit reason:
--   true  — definitive: has data and NO staff login, staff audited action or staff data for 48h,
--           and no unresolved-writer activity in the window
--   false — active (a staff signal inside the window) or nothing to neglect yet (no data)
--   NULL  — no definitive verdict: schema drift, or recent activity in mixed/unproven tables
create or replace function fn_platform_inactive_alerts() returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_ok boolean := true;
begin
  perform fn_require_platform_operator();
  -- query_canceled (statement_timeout) is NOT caught by WHEN OTHERS, so it is named explicitly
  begin perform fn_platform_activity_refresh(false); exception when query_canceled or others then v_ok := false; raise notice 'activity refresh skipped: %', sqlstate; end;
  return coalesce((select jsonb_agg(jsonb_build_object(
      'id', o.id,
      'name_ar', o.name_ar,
      'slug', o.guest_slug,
      'has_data', s.has_data,
      'last_login_at', s.last_login_at,
      'last_staff_action_at', s.last_staff_action_at,
      'last_staff_data_at', s.last_staff_data_at,
      'last_staff_data_computed_at', s.last_staff_data_computed_at,
      'staff_data_within_48h', s.staff_data_within_window,
      'alert_48h', case
        when s.organization_id is null then null
        when s.coverage <> 'complete' then null
        when not v_ok or s.computed_at < now() - interval '30 minutes' then null
        when s.staff_data_within_window
          or s.last_login_at > now() - interval '48 hours'
          or s.last_staff_action_at > now() - interval '48 hours' then false
        when o.exited_at is not null then false
        when o.created_at > now() - interval '48 hours' then false
        when cardinality(s.unresolved_recent) > 0 then null
        when not v_ok or s.computed_at < now() - interval '30 minutes' then null
        else true end,
      'alert_reason', case
        when s.organization_id is null then 'no_snapshot_yet'
        when s.coverage <> 'complete' then 'schema_drift_unverified_inventory'
        when not v_ok or s.computed_at < now() - interval '30 minutes' then 'snapshot_stale_refresh_unavailable'
        when s.staff_data_within_window
          or s.last_login_at > now() - interval '48 hours'
          or s.last_staff_action_at > now() - interval '48 hours' then 'staff_activity_within_48h'
        when o.exited_at is not null then 'hotel_exited'
        when o.created_at > now() - interval '48 hours' then 'registered_within_48h'
        when cardinality(s.unresolved_recent) > 0
          then 'unresolved_writer_activity: ' || array_to_string(s.unresolved_recent, ', ')
        when not v_ok or s.computed_at < now() - interval '30 minutes' then 'snapshot_stale_refresh_unavailable'
        else 'no_staff_login_action_or_data_for_48h' end,
      'coverage', coalesce(s.coverage, 'unknown'),
      'refresh_ok', v_ok,
      'computed_at', s.computed_at
    ) order by o.created_at)
    from organizations o left join platform_activity_snapshots s on s.organization_id = o.id), '[]'::jsonb);
end $$;
revoke all on function fn_platform_inactive_alerts() from public, anon;
grant execute on function fn_platform_inactive_alerts() to authenticated;

-- 0082's operator dashboard gains the alert fields (additive jsonb keys; existing keys unchanged).
create or replace function fn_platform_hotels() returns jsonb language plpgsql security definer set search_path=public as $$
declare v_ok boolean := true;
begin perform fn_require_platform_operator();
begin perform fn_platform_activity_refresh(false); exception when query_canceled or others then v_ok := false; raise notice 'activity refresh skipped: %', sqlstate; end;
return coalesce((select jsonb_agg(jsonb_build_object('id',o.id,'name_ar',o.name_ar,'slug',o.guest_slug,'status',o.platform_status,'branches',(select count(*) from branches b where b.organization_id=o.id),'pending_owner_id',(select s.id from staff_profiles s where s.organization_id=o.id and s.role='owner' and s.is_active and s.auth_user_id is null order by s.created_at limit 1),'owner_invited',(select bool_or(s.auth_user_id is not null) from staff_profiles s where s.organization_id=o.id and s.role='owner'),'last_activity_at',greatest(pa.last_login_at,pa.last_staff_action_at,pa.last_staff_data_at),'last_staff_data_computed_at',pa.last_staff_data_computed_at,'activity_coverage',coalesce(pa.coverage,'unknown'),'inactive_48h',case when pa.coverage is distinct from 'complete' then null when not v_ok or pa.computed_at < now() - interval '30 minutes' then null when pa.staff_data_within_window or pa.last_login_at > now() - interval '48 hours' or pa.last_staff_action_at > now() - interval '48 hours' then false when o.exited_at is not null then false when o.created_at > now() - interval '48 hours' then false when cardinality(pa.unresolved_recent) > 0 then null when not v_ok or pa.computed_at < now() - interval '30 minutes' then null else true end,'inactivity_reason',case when pa.coverage is distinct from 'complete' then 'schema_drift_unverified_inventory' when not v_ok or pa.computed_at < now() - interval '30 minutes' then 'snapshot_stale_refresh_unavailable' when pa.staff_data_within_window or pa.last_login_at > now() - interval '48 hours' or pa.last_staff_action_at > now() - interval '48 hours' then 'staff_activity_within_48h' when o.exited_at is not null then 'hotel_exited' when o.created_at > now() - interval '48 hours' then 'registered_within_48h' when cardinality(pa.unresolved_recent) > 0 then 'unresolved_writer_activity: ' || array_to_string(pa.unresolved_recent, ', ') when not v_ok or pa.computed_at < now() - interval '30 minutes' then 'snapshot_stale_refresh_unavailable' else 'no_staff_login_action_or_data_for_48h' end,'activity_refresh_ok',v_ok) order by o.created_at) from organizations o left join platform_activity_snapshots pa on pa.organization_id=o.id),'[]'::jsonb);end $$;
revoke all on function fn_platform_hotels() from public,anon;
grant execute on function fn_platform_hotels() to authenticated;
