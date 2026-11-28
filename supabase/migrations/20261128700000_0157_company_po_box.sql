-- 0157 (LOCAL DRAFT, NOT APPLIED, NOT REVIEWED): company P.O. box on a company reservation, next to the VAT number (0142).
-- Only the P.O. box is added. The national address stays optional exactly as in 0156; nothing new is required.
alter table reservations add column if not exists company_po_box text;
alter table reservations drop constraint if exists reservations_company_po_box_chk;
alter table reservations add constraint reservations_company_po_box_chk
  -- free text like company_name; only hygiene (trimmed, not empty, no control characters), no postal or legal format
  check (company_po_box is null or (company_po_box = btrim(company_po_box) and company_po_box <> '' and company_po_box !~ '[[:cntrl:]]'));

-- New 5-argument form. p_po_box has no default, so a caller of the 5-argument form cannot clear it by omission.
-- The 4-argument form (uuid, text, jsonb, int) that the currently served client calls is KEPT below as a wrapper, so the
-- old client keeps working between this migration and the publish of the new client (no broken window).
create or replace function fn_staff_set_company_tax(p_reservation uuid, p_vat text, p_address jsonb, p_po_box text, p_expected_version int default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r reservations%rowtype;
begin
  perform fn_require_role('owner','manager','supervisor');
  select * into r from reservations where id = p_reservation for update;
  if not found then raise exception 'RESERVATION_NOT_FOUND'; end if;
  perform fn_require_branch(r.branch_id);
  perform fn_check_version_strict(r.version, p_expected_version);
  if p_vat is not null and p_vat !~ '^3[0-9]{13}3$' then raise exception 'VALIDATION: vat_number'; end if;
  if p_po_box is not null and (p_po_box <> btrim(p_po_box) or p_po_box = '' or p_po_box ~ '[[:cntrl:]]') then raise exception 'VALIDATION: po_box'; end if;
  if p_address is not null and not (
       coalesce(p_address->>'street','') <> ''
   and coalesce(p_address->>'city','') <> ''
   and coalesce(p_address->>'district','') <> ''
   and coalesce(p_address->>'building_number','') ~ '^[0-9]{4}$'
   and coalesce(p_address->>'postal_code','') ~ '^[0-9]{5}$') then raise exception 'VALIDATION: company_address'; end if;
  update reservations set company_vat_number = p_vat, company_address = p_address, company_po_box = p_po_box, version = version + 1 where id = r.id;
  return jsonb_build_object('ok', true);
end $$;
revoke all on function fn_staff_set_company_tax(uuid, text, jsonb, text, int) from public, anon;
grant execute on function fn_staff_set_company_tax(uuid, text, jsonb, text, int) to authenticated;

-- Backward-compatible 4-argument form: the old client names p_reservation, p_vat, p_address, p_expected_version. It never
-- knew about the P.O. box, so it must KEEP the current one (not clear it). It checks role and branch first, then reads the
-- current value and delegates, so the strict version check, row lock and validation are the 5-argument function's.
-- Overload resolution: a named call with p_po_box can only match the 5-argument form; a named call without p_po_box (or a
-- positional call of 4 typed arguments with an integer 4th) can only match this one.
create or replace function fn_staff_set_company_tax(p_reservation uuid, p_vat text, p_address jsonb, p_expected_version int default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r reservations%rowtype;
begin
  -- the role and branch guards come BEFORE any read of the reservation, as in the 5-argument function (function-scope rule FS01)
  perform fn_require_role('owner','manager','supervisor');
  select * into r from reservations where id = p_reservation;
  if not found then raise exception 'RESERVATION_NOT_FOUND'; end if;
  perform fn_require_branch(r.branch_id);
  return fn_staff_set_company_tax(p_reservation, p_vat, p_address, r.company_po_box, p_expected_version);
end $$;
revoke all on function fn_staff_set_company_tax(uuid, text, jsonb, int) from public, anon;
grant execute on function fn_staff_set_company_tax(uuid, text, jsonb, int) to authenticated;

-- the role mask (0143) also hides the P.O. box from roles that do not see money. Body is 0143's, one more exclusion only.
CREATE OR REPLACE FUNCTION public.fn_reservation_detail__impl(p_reservation uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select case when r.branch_id in (select fn_user_branch_ids()) then jsonb_build_object(
    'reservation', case when fn_sees_money() then to_jsonb(r) - 'notes'
                        else to_jsonb(r) - 'notes' - 'total_halalas' - 'paid_halalas' - 'rent_amount_halalas' - 'discount_halalas' - 'addons_halalas' - 'taxes_halalas'
                             - 'balance_due_halalas' - 'deposit_balance_halalas' - 'refunded_halalas' - 'nightly_rate_halalas' - 'payment_status' - 'company_name' - 'company_vat_number' - 'company_address' - 'company_po_box' - 'gov_registration_ref'
                             - 'platform_collects' end,
    'notes', r.notes,
    'source', (select jsonb_build_object('name', name, 'code', code, 'kind', kind) from booking_sources where id = r.source_id),
    'category', (select name_ar from room_categories where id = r.room_category_id),
    'room', (select jsonb_build_object('id', id, 'room_number', room_number, 'status', status, 'cleanliness', cleanliness) from rooms where id = r.room_id),
    'guests', case when fn_sees_money() then (select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'is_primary', g.is_primary, 'full_name', g.full_name,
                 'identity_type', g.identity_type, 'identity_number_last4', g.identity_number_last4, 'nationality', g.nationality,
                 'phone', case when fn_has_role('owner','manager','supervisor') then g.phone end, 'relationship', g.relationship, 'birth_date', case when fn_has_role('owner','manager','supervisor') then g.birth_date end,
                 'verification_status', g.verification_status, 'data_submitted', g.data_submitted, 'entry_path', g.entry_path,
                 'verified_at', g.verified_at, 'verified_by', (select full_name from staff_profiles where id = g.verified_by),
                 'profile_id', g.guest_profile_id,
                 'profile_mismatch', exists (select 1 from guest_profiles gp where gp.id = g.guest_profile_id and gp.identity_fingerprint is not null
                                              and g.identity_fingerprint is not null and gp.identity_fingerprint <> g.identity_fingerprint)) order by g.is_primary desc, g.created_at), '[]'::jsonb)
               from reservation_guests g where g.reservation_id = r.id) end,
    'bans', case when fn_has_role('owner','manager','supervisor') then fn_reservation_ban_matches(r.id) end,
    'guest_profile', case when fn_has_role('owner','manager','supervisor') then (select jsonb_build_object('id', gp.id, 'rating', gp.rating, 'rating_note', gp.rating_note,
                        'rated_at', gp.rated_at, 'rated_by', (select full_name from staff_profiles where id = gp.rated_by),
                        'stays', (select count(distinct g2.reservation_id) from reservation_guests g2 where g2.guest_profile_id = gp.id))
                      from reservation_guests g join guest_profiles gp on gp.id = g.guest_profile_id where g.reservation_id = r.id and g.is_primary order by g.created_at limit 1) end,
    'hold', case when coalesce(r.security_hold, false) then jsonb_build_object('reason', r.security_hold_reason, 'at', r.security_hold_at,
                                                                              'by', (select full_name from staff_profiles where id = r.security_hold_by)) end,
    'platform', case when exists (select 1 from booking_sources s where s.id = r.source_id and s.kind = 'external') then jsonb_build_object(
                  'booked_on', r.platform_booked_on, 'collects', case when fn_sees_money() then r.platform_collects end,
                  'verified_at', r.platform_verified_at, 'verified_by', (select full_name from staff_profiles where id = r.platform_verified_by),
                  'cancel_reference', r.cancel_reference) end,
    'acknowledgements', case when fn_sees_money() then fn_ack_list(r.id) end,
    'allocations', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'room_number', rm.room_number, 'from_date', a.from_date, 'to_date', a.to_date, 'status', a.status, 'reason', a.reason, 'created_at', a.created_at) order by a.from_date, a.created_at), '[]'::jsonb)
                    from reservation_allocations a join rooms rm on rm.id = a.room_id where a.reservation_id = r.id),
    'charges', case when fn_sees_money() then
                 (select coalesce(jsonb_agg(to_jsonb(c) || jsonb_build_object('invoiced_halalas', coalesce((
                      select sum((l->>'amount_halalas')::bigint) from invoices i cross join lateral jsonb_array_elements(i.snapshot->'lines') l
                       where i.reservation_id = r.id and i.status = 'issued' and (l->>'charge_id')::uuid = c.id), 0)) order by c.created_at), '[]'::jsonb)
                    from reservation_charges c where c.reservation_id = r.id) end,
    'vouchers', case when fn_sees_money() then
                 (select coalesce(jsonb_agg((to_jsonb(v) - 'content_hash') || jsonb_build_object(
                      'created_by_name', (select full_name from staff_profiles where id = v.created_by),
                      'original_number', (select number from financial_vouchers o where o.id = v.original_voucher_id),
                      'replaced_by_number', (select x.number from financial_vouchers x where x.original_voucher_id = v.id order by x.created_at desc limit 1))
                    order by v.occurred_at), '[]'::jsonb) from financial_vouchers v where v.reservation_id = r.id) end,
    'invoices', case when fn_sees_money() then
                 (select coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'number', i.number, 'status', i.status, 'scope', i.scope, 'origin', i.origin, 'version', i.version,
                      'subtotal_halalas', i.subtotal_halalas, 'tax_halalas', i.tax_halalas, 'total_halalas', i.total_halalas,
                      'issued_at', i.issued_at, 'issued_by', (select full_name from staff_profiles where id = i.issued_by),
                      'updated_at', i.updated_at, 'updated_by', (select full_name from staff_profiles where id = i.updated_by),
                      'cancelled_at', i.cancelled_at, 'cancel_reason', i.cancel_reason,
                      'period_from', i.period_from, 'period_to', i.period_to, 'bill_to', i.bill_to, 'lines', i.snapshot->'lines', 'versions', i.versions)
                    order by i.issued_at), '[]'::jsonb) from invoices i where i.reservation_id = r.id) end,
    'invoicing', case when fn_sees_money() then jsonb_build_object('uninvoiced_halalas', fn_uninvoiced_value(r.id)) end,
    'finance', case when fn_sees_money() then fn_reservation_finance_internal(r.id) end,
    'history', case when fn_has_role('owner','manager','supervisor') then (select coalesce(jsonb_agg(jsonb_build_object('action', e.action, 'at', e.created_at, 'actor', (select full_name from staff_profiles where id = e.actor_id), 'details', case when fn_history_details_allowed(true) then e.details else jsonb_build_object('reason', e.details->'reason') end) order by e.created_at desc), '[]'::jsonb)
                from (select * from audit_events where entity_id = r.id order by created_at desc limit 50) e) end
  ) end
  from reservations r where r.id = p_reservation;
$function$;
