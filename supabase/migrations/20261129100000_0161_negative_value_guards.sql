-- 0161: 4.10 negative values, server side. Refuse negative AI limits/budgets/timeouts and negative room capacities. CREATE OR REPLACE of two functions, one added guard line each; no table, no data change; grants kept.
-- Evidence: tests/release-proof/neg_probe.sql on a synthetic PG16 DB after the full suite: the owner could store daily_request_limit=-100,
-- per_session_message_limit=-20, daily_token_budget=-100000 (fn_admin_update_ai_settings) and base_capacity=-2, max_capacity=-3
-- (fn_admin_upsert_room_category). Every other amount/quantity RPC probed already refuses negatives.
-- Bodies below are the current definitions (copied from the catalog) with ONE added guard line each; nothing else changed. CREATE OR REPLACE keeps grants.
-- Needs the Arabic text for 'negative_value' in src/lib/api.ts VALIDATION_AR (included in the UI patch).
begin;
CREATE OR REPLACE FUNCTION public.fn_admin_update_ai_settings(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions'
AS $function$
declare v_fallbacks text[]; v_previous text[];
begin
  perform fn_require_role('owner');
  perform fn_require_cap('security');
  -- 4.10: a negative limit, budget or timeout is refused here, not stored
  if exists (select 1 from jsonb_each_text(p) e where e.key = any(array['temperature','max_output_tokens','timeout_ms','daily_request_limit','daily_token_budget','per_session_message_limit','ops_daily_request_limit','guard_repeat_limit','guard_burst_messages','guard_burst_minutes','guard_conversation_tokens','guest_otp_after_messages','guest_device_daily_message_limit','guest_branch_daily_message_limit','guest_otp_device_hourly_limit','guest_otp_phone_hourly_limit','guest_otp_cooldown_seconds']) and nullif(btrim(e.value), '') is not null and btrim(e.value) ~ '^[-−–]') then raise exception 'VALIDATION: negative_value'; end if;
  if p ? 'fallback_models' then
    if jsonb_typeof(p->'fallback_models') <> 'array' then raise exception 'VALIDATION: fallback_models must be a list'; end if;
    select coalesce(array_agg(m order by i), '{}') into v_fallbacks
    from (select lower(btrim(e.v)) as m, min(e.i) as i
          from jsonb_array_elements_text(p->'fallback_models') with ordinality as e(v, i)
          where btrim(e.v) <> ''
          group by 1) s;
    if cardinality(v_fallbacks) > 3 then raise exception 'VALIDATION: at most 3 fallback models'; end if;
    if exists (select 1 from unnest(v_fallbacks) m where m !~ '^[a-z0-9][a-z0-9.-]{0,62}$') then
      raise exception 'VALIDATION: fallback_models must be model ids (a-z 0-9 . -)';
    end if;
  end if;
  insert into ai_settings(organization_id) values (fn_user_org_id()) on conflict do nothing;
  select fallback_models into v_previous from ai_settings where organization_id = fn_user_org_id();
  begin
    update ai_settings set
      enabled = coalesce((p->>'enabled')::boolean, enabled),
      provider = coalesce(p->>'provider', provider),
      model = coalesce(nullif(trim(p->>'model'),''), model),
      fallback_models = coalesce(v_fallbacks, fallback_models),
      temperature = coalesce((p->>'temperature')::numeric, temperature),
      max_output_tokens = coalesce((p->>'max_output_tokens')::int, max_output_tokens),
      timeout_ms = coalesce((p->>'timeout_ms')::int, timeout_ms),
      daily_request_limit = coalesce((p->>'daily_request_limit')::int, daily_request_limit),
      daily_token_budget = coalesce((p->>'daily_token_budget')::int, daily_token_budget),
      per_session_message_limit = coalesce((p->>'per_session_message_limit')::int, per_session_message_limit),
      strict_scope = coalesce((p->>'strict_scope')::boolean, strict_scope),
      extra_instructions = coalesce(p->>'extra_instructions', extra_instructions),
      ops_enabled = coalesce((p->>'ops_enabled')::boolean, ops_enabled),
      ops_daily_request_limit = coalesce((p->>'ops_daily_request_limit')::int, ops_daily_request_limit),
      briefing_with_insights = coalesce((p->>'briefing_with_insights')::boolean, briefing_with_insights),
      guard_repeat_limit = coalesce((p->>'guard_repeat_limit')::int, guard_repeat_limit),
      guard_burst_messages = coalesce((p->>'guard_burst_messages')::int, guard_burst_messages),
      guard_burst_minutes = coalesce((p->>'guard_burst_minutes')::int, guard_burst_minutes),
      guard_conversation_tokens = coalesce((p->>'guard_conversation_tokens')::int, guard_conversation_tokens),
      guest_otp_after_messages = coalesce((p->>'guest_otp_after_messages')::int, guest_otp_after_messages),
      guest_device_daily_message_limit = coalesce((p->>'guest_device_daily_message_limit')::int, guest_device_daily_message_limit),
      guest_branch_daily_message_limit = coalesce((p->>'guest_branch_daily_message_limit')::int, guest_branch_daily_message_limit),
      guest_otp_device_hourly_limit = coalesce((p->>'guest_otp_device_hourly_limit')::int, guest_otp_device_hourly_limit),
      guest_otp_phone_hourly_limit = coalesce((p->>'guest_otp_phone_hourly_limit')::int, guest_otp_phone_hourly_limit),
      guest_otp_cooldown_seconds = coalesce((p->>'guest_otp_cooldown_seconds')::int, guest_otp_cooldown_seconds),
      updated_by = fn_staff_id(), updated_at = now()
    where organization_id = fn_user_org_id();
  exception when check_violation then
    raise exception 'VALIDATION: ai_guard';
  end;
  perform fn_audit(fn_user_org_id(), null, fn_staff_id(), 'ai_settings_updated', 'ai_settings', fn_user_org_id(),
    (p - 'extra_instructions' - 'fallback_models')
    || case when v_fallbacks is null then '{}'::jsonb
            else jsonb_build_object('fallback_models', to_jsonb(v_fallbacks), 'previous_fallback_models', to_jsonb(v_previous)) end);
  return jsonb_build_object('ok', true);
end $function$;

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
    insert into room_categories(organization_id, branch_id, name_ar, name_en, description, base_capacity, max_capacity, base_price_halalas, amenities, is_public, sort_order,
                                weekly_price_halalas, monthly_price_halalas, min_nightly_halalas, price_mode)
    values (fn_user_org_id(), v_branch, trim(p->>'name_ar'), p->>'name_en', p->>'description', coalesce((p->>'base_capacity')::int,2), coalesce((p->>'max_capacity')::int,4),
            (p->>'base_price_halalas')::bigint, coalesce((select array_agg(x) from jsonb_array_elements_text(coalesce(p->'amenities','[]'::jsonb)) x), '{}'),
            coalesce((p->>'is_public')::boolean, true), coalesce((p->>'sort_order')::int, 0),
            nullif(p->>'weekly_price_halalas', '')::bigint, nullif(p->>'monthly_price_halalas', '')::bigint, nullif(p->>'min_nightly_halalas', '')::bigint,
            coalesce(p->>'price_mode', 'unified')) returning * into c;
    perform fn_audit_change(c.branch_id, 'room_category.created', 'room_category', c.id, null, to_jsonb(c));
  else
    select * into c from room_categories where id = v_id for update;
    if not found then raise exception 'NOT_FOUND'; end if;
    perform fn_require_branch(c.branch_id);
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

commit;
