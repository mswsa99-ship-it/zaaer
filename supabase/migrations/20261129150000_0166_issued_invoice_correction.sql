-- 0166: correcting an issued invoice (new implementation, written 30 Nov 2026 from the real develop 49cb24c interfaces).
--
-- Requirement (the user's own words, 29 Nov 2026): 19:04:13 (voice) under the
-- Zakat rules an invoice is never edited, any change is a cancellation of the invoice with a replacement invoice recorded;
-- 19:17:16 «نعم اشعار دائن وفاتورة بديله» (a credit note linked to the original, and a replacement invoice with a new number).
--
-- What this migration does
--   * An issued invoice is never edited in place: fn_staff_edit_invoice refuses it (ISSUED_USE_CORRECTION) and points to the
--     correction. Plain cancellation (fn_cancel_invoice) is NOT changed by this migration (open policy, see below), except that
--     an invoice that already has a credit note is not cancelled as well (INVOICE_ALREADY_CORRECTED).
--   * fn_staff_correct_invoice: one atomic call. It issues a credit note for the full amounts of the issued original, linked
--     to it, and a replacement invoice with a new number (replaces_invoice_id) carrying the corrected bill-to / period / lines.
--     The original row is not touched. A mandatory reason, a review item and audit entries. The replacement is a copy of the original
--     (lines, totals) unless a recompute is asked for (a period given, or recompute = true). Authority (candidate, pending review): the owner;
--     in individual page-access mode the page action /staff/payments delete (no role or capability test); in legacy mode the
--     roles owner and manager; any other state is refused (fail closed).
--   * "Credited" is derived: an invoice with a credit note against it is no longer live. Every reader that counted
--     status = 'issued' (shares, markers, uninvoiced value, period-overlap checks, the stay detail) now counts only LIVE
--     invoices: status issued, doc_kind invoice, no credit note. Before this a credit note (an issued row with positive
--     amounts) was counted as invoiced.
--   * A trigger makes the rows of invoices immutable once written (only e_invoice_ref may be set once, from null).
-- Not decided here (kept as in develop 49cb24c): plain cancellation of an issued invoice that was not corrected (the user's originals
-- settle edit = credit note + replacement, not a cancellation with no replacement), the e-invoicing reporting itself
-- (no Fatoora integration), standard/simplified split, buyer VAT/address. This is not a claim of full ZATCA compliance.
do $pre$ begin
  if to_regprocedure('public.fn_staff_edit_invoice(jsonb)') is null or to_regprocedure('public.fn_cancel_invoice__impl(uuid,text)') is null
     or to_regprocedure('public.fn_require_cap(text)') is null then
    raise exception '0166 needs the develop 49cb24c invoice functions';
  end if;
end $pre$;
do $g$ declare r record; begin
  if md5(pg_get_functiondef('public.fn_cancel_invoice__impl(uuid,text)'::regprocedure)) <> '3bd05e64eec4ccb705c2ef7f21e0c282' then raise exception '0166: public.fn_cancel_invoice__impl(uuid,text) is not in the develop 49cb24c shape'; end if;
  if md5(pg_get_functiondef('public.fn_invoice_shares(uuid,date,date,uuid)'::regprocedure)) <> '9295510cba78303b28d5720ca2154d61' then raise exception '0166: public.fn_invoice_shares(uuid,date,date,uuid) is not in the develop 49cb24c shape'; end if;
  if md5(pg_get_functiondef('public.fn_sync_invoice_markers(uuid)'::regprocedure)) <> 'e5924623d782255b9a2009dfbaf58277' then raise exception '0166: public.fn_sync_invoice_markers(uuid) is not in the develop 49cb24c shape'; end if;
  if md5(pg_get_functiondef('public.fn_issue_invoice(uuid,text,date,date,text,jsonb)'::regprocedure)) <> '7168d620ed49011ae7cb88e2282ca908' then raise exception '0166: public.fn_issue_invoice(uuid,text,date,date,text,jsonb) is not in the develop 49cb24c shape'; end if;
  if md5(pg_get_functiondef('public.fn_invoice_preview(jsonb)'::regprocedure)) <> '78bcd3473568cd8dfaf6e0bc6b3d829c' then raise exception '0166: public.fn_invoice_preview(jsonb) is not in the develop 49cb24c shape'; end if;
  if md5(pg_get_functiondef('public.fn_staff_issue_invoice(jsonb)'::regprocedure)) <> '2eaa2eed6c3b22f5b11cb2441948d510' then raise exception '0166: public.fn_staff_issue_invoice(jsonb) is not in the develop 49cb24c shape'; end if;
  if md5(pg_get_functiondef('public.fn_uninvoiced_value(uuid)'::regprocedure)) <> '4ead4d52b9db49183133da19672b9c1b' then raise exception '0166: public.fn_uninvoiced_value(uuid) is not in the develop 49cb24c shape'; end if;
  if md5(pg_get_functiondef('public.fn_reservation_detail__impl(uuid)'::regprocedure)) <> 'afcc29e0c2828d01a7d909bbf105ff97' then raise exception '0166: public.fn_reservation_detail__impl(uuid) is not in the develop 49cb24c shape'; end if;
end $g$;

alter table invoices add column if not exists replaces_invoice_id uuid references invoices(id);
do $$ begin
  alter table invoices add constraint invoices_replaces_shape check (replaces_invoice_id is null or (doc_kind = 'invoice' and replaces_invoice_id <> id));
exception when duplicate_object then null; end $$;
create unique index if not exists uniq_invoices_replaces_invoice_id on invoices(replaces_invoice_id) where replaces_invoice_id is not null;
drop trigger if exists zz_hotel_pointers on public.invoices;
create trigger zz_hotel_pointers after insert or update of branch_id, reservation_id, updated_by, credit_note_of, replaces_invoice_id, organization_id on public.invoices
  for each row execute function fn_hotel_pointers('branch_id', 'branches', 'reservation_id', 'reservations', 'updated_by', 'staff_profiles', 'credit_note_of', 'invoices', 'replaces_invoice_id', 'invoices');

-- public.fn_cancel_invoice__impl(uuid,text): develop 49cb24c body plus one guard
CREATE OR REPLACE FUNCTION public.fn_cancel_invoice__impl(p_invoice uuid, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare inv invoices%rowtype; r reservations%rowtype;
begin
  perform fn_require_role('owner', 'manager');
  if coalesce(trim(p_reason), '') = '' then raise exception 'VALIDATION: reason'; end if;
  select * into inv from invoices where id = p_invoice;
  if not found then raise exception 'NOT_FOUND'; end if;
  select * into r from reservations where id = inv.reservation_id for update;
  perform fn_require_branch(inv.branch_id);
  select * into inv from invoices where id = inv.id for update;
  if inv.status <> 'issued' then raise exception 'INVOICE_STATUS_INVALID'; end if;
  if inv.doc_kind <> 'invoice' then raise exception 'INVOICE_STATUS_INVALID'; end if;
  if exists (select 1 from invoices x where x.credit_note_of = inv.id) then raise exception 'INVOICE_ALREADY_CORRECTED'; end if;
  if inv.e_invoice_ref is not null then raise exception 'E_INVOICED_USE_CREDIT_NOTE'; end if;
  update invoices set status = 'cancelled', cancelled_at = now(), cancelled_by = fn_staff_id(), cancel_reason = p_reason where id = inv.id;
  perform fn_sync_invoice_markers(r.id);
  perform fn_add_review_item(inv.branch_id, 'invoice_cancelled', 'invoice', inv.id, r.id, 'إلغاء الفاتورة ' || inv.number, p_reason,
    jsonb_build_object('number', inv.number, 'total_halalas', inv.total_halalas));
  perform fn_audit_change(inv.branch_id, 'invoice.cancelled', 'invoice', inv.id, jsonb_build_object('status', 'issued'), jsonb_build_object('status', 'cancelled'), p_reason);
  return jsonb_build_object('ok', true);
end $function$;

-- public.fn_invoice_shares(uuid,date,date,uuid)
CREATE OR REPLACE FUNCTION public.fn_invoice_shares(p_reservation uuid, p_from date, p_to date, p_exclude uuid DEFAULT NULL::uuid)
 RETURNS TABLE(charge_id uuid, kind text, description text, quantity numeric, unit_price_halalas bigint, total_halalas bigint, invoiced_halalas bigint, share_halalas bigint, service_from date, service_to date, created_at timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare c record; lft bigint; s bigint; k text; sf date; st date; weighted boolean;
begin
  for c in
    select rc.id, rc.kind, rc.description, rc.quantity, rc.unit_price_halalas, rc.total_halalas, rc.service_from, rc.service_to, rc.created_at,
           coalesce(x.amt, 0) as invoiced, b.kind as base_kind, b.service_from as base_from, b.service_to as base_to
      from reservation_charges rc
      left join (select (l->>'charge_id')::uuid as cid, sum((l->>'amount_halalas')::bigint) as amt
                   from invoices i cross join lateral jsonb_array_elements(i.snapshot->'lines') l
                  where i.reservation_id = p_reservation and i.status = 'issued' and i.doc_kind = 'invoice' and not exists (select 1 from invoices cn where cn.credit_note_of = i.id) and (p_exclude is null or i.id <> p_exclude)
                  group by 1) x on x.cid = rc.id
      left join reservation_charges b on b.id = rc.base_charge_id
     where rc.reservation_id = p_reservation and rc.total_halalas <> 0
     order by rc.created_at, rc.kind = 'tax', rc.id
  loop
    lft := c.total_halalas - c.invoiced;
    if lft = 0 then continue; end if;
    if p_from is null then
      s := lft;
    else
      -- a tax line follows its line's kind and period
      k := coalesce(c.base_kind, c.kind); sf := coalesce(c.base_from, c.service_from); st := coalesce(c.base_to, c.service_to);
      if sf = st then
        s := case when sf >= p_from and sf <= p_to then lft else 0 end;
      else
        weighted := k in ('discount', 'adjustment');
        s := fn_charge_part(p_reservation, c.total_halalas, weighted, sf, st, p_to)
           - fn_charge_part(p_reservation, c.total_halalas, weighted, sf, st, p_from);
        if c.total_halalas > 0 then s := greatest(0, least(s, lft)); else s := least(0, greatest(s, lft)); end if;
      end if;
    end if;
    if s = 0 then continue; end if;
    charge_id := c.id; kind := c.kind; description := c.description; quantity := c.quantity; unit_price_halalas := c.unit_price_halalas;
    total_halalas := c.total_halalas; invoiced_halalas := c.invoiced; share_halalas := s; service_from := c.service_from; service_to := c.service_to;
    created_at := c.created_at;
    return next;
  end loop;
end $function$;

-- public.fn_sync_invoice_markers(uuid)
CREATE OR REPLACE FUNCTION public.fn_sync_invoice_markers(p_reservation uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  update reservation_charges rc set invoice_id = m.done
    from (select c.id,
                 case when c.total_halalas <> 0 and coalesce(x.amt, 0) = c.total_halalas then x.last_invoice end as done
            from reservation_charges c
            left join (select (l->>'charge_id')::uuid as cid, sum((l->>'amount_halalas')::bigint) as amt,
                              (array_agg(i.id order by coalesce(i.updated_at, i.issued_at) desc, i.id desc))[1] as last_invoice
                         from invoices i cross join lateral jsonb_array_elements(i.snapshot->'lines') l
                        where i.reservation_id = p_reservation and i.status = 'issued' and i.doc_kind = 'invoice' and not exists (select 1 from invoices cn where cn.credit_note_of = i.id)
                        group by 1) x on x.cid = c.id
           where c.reservation_id = p_reservation) m
   where rc.id = m.id and rc.invoice_id is distinct from m.done;
end $function$;

-- public.fn_issue_invoice(uuid,text,date,date,text,jsonb)
CREATE OR REPLACE FUNCTION public.fn_issue_invoice(p_reservation uuid, p_scope text, p_from date, p_to date, p_origin text, p_bill_to jsonb DEFAULT NULL::jsonb)
 RETURNS invoices
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r reservations%rowtype; b branches%rowtype; gname text; inv invoices%rowtype; lines jsonb; sub bigint; tax bigint; n int; pf date; pt date; bt jsonb;
begin
  if p_scope not in ('period', 'remaining') then raise exception 'VALIDATION: scope'; end if;
  select * into r from reservations where id = p_reservation;
  if p_scope = 'period' then
    if p_from is null or p_to is null or p_to <= p_from then raise exception 'VALIDATION: period'; end if;
    if exists (select 1 from invoices i where i.reservation_id = r.id and i.status = 'issued' and i.doc_kind = 'invoice' and not exists (select 1 from invoices cn where cn.credit_note_of = i.id) and i.scope = 'period'
                                         and i.period_from < p_to and p_from < i.period_to) then
      raise exception 'INVOICE_PERIOD_OVERLAP: another invoice of this stay covers part of the period';
    end if;
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('charge_id', s.charge_id, 'kind', s.kind, 'description', s.description, 'quantity', s.quantity,
                                               'unit_price_halalas', s.unit_price_halalas, 'total_halalas', s.total_halalas,
                                               'amount_halalas', s.share_halalas, 'service_from', s.service_from, 'service_to', s.service_to)
                            order by s.created_at, s.kind = 'tax', s.charge_id), '[]'::jsonb),
         coalesce(sum(s.share_halalas) filter (where s.kind <> 'tax'), 0), coalesce(sum(s.share_halalas) filter (where s.kind = 'tax'), 0),
         count(*), min(s.service_from), max(s.service_to)
    into lines, sub, tax, n, pf, pt
    from fn_invoice_shares(r.id, case when p_scope = 'period' then p_from end, case when p_scope = 'period' then p_to end) s;
  if n = 0 then return null; end if;
  -- a period invoice keeps its period; the rest of a stay is dated by the lines it carries
  if p_scope = 'period' then pf := p_from; pt := p_to; end if;
  select * into b from branches where id = r.branch_id;
  select full_name into gname from reservation_guests where reservation_id = r.id and is_primary limit 1;
  bt := jsonb_strip_nulls(jsonb_build_object('name', coalesce(nullif(trim(coalesce(p_bill_to->>'name', '')), ''), gname),
                                             'note', nullif(trim(coalesce(p_bill_to->>'note', '')), '')));
  insert into invoices(organization_id, branch_id, reservation_id, number, period_from, period_to, scope, origin, bill_to, snapshot,
                       subtotal_halalas, tax_halalas, total_halalas, issued_by)
  values (r.organization_id, r.branch_id, r.id, fn_next_document_number(r.organization_id, 'invoice', 'INV'), pf, pt, p_scope, p_origin, bt,
          jsonb_build_object('property', jsonb_build_object('name', b.name_ar, 'tax_number', b.tax_number, 'commercial_register', b.commercial_register, 'address', b.address),
                             'guest', jsonb_build_object('name', gname), 'bill_to', bt,
                             'reservation', jsonb_build_object('internal_ref', r.internal_ref, 'external_ref', r.external_ref, 'check_in', r.check_in, 'check_out', r.check_out,
                                                               'room', (select room_number from rooms where id = r.room_id)),
                             'period', jsonb_build_object('from', pf, 'to', pt, 'scope', p_scope, 'requested', p_scope = 'period'),
                             'origin', p_origin, 'charge_ids', (select coalesce(jsonb_agg(x->'charge_id'), '[]'::jsonb) from jsonb_array_elements(lines) x),
                             'lines', lines, 'tax_rate_bp', coalesce(r.tax_rate_bp, b.tax_rate_bp)),
          sub, tax, sub + tax, fn_staff_id())
  returning * into inv;
  perform fn_sync_invoice_markers(r.id);
  perform fn_audit_change(r.branch_id, 'invoice.issued', 'invoice', inv.id, null,
    jsonb_build_object('number', inv.number, 'total_halalas', inv.total_halalas, 'reservation_id', r.id, 'scope', p_scope, 'origin', p_origin,
                       'period_from', pf, 'period_to', pt, 'line_count', n));
  return inv;
end $function$;

-- public.fn_invoice_preview(jsonb)
CREATE OR REPLACE FUNCTION public.fn_invoice_preview(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r reservations%rowtype; inv invoices%rowtype; pf date := nullif(p->>'from', '')::date; pt date := nullif(p->>'to', '')::date;
        lines jsonb; sub bigint; tax bigint; n int; problems text[] := '{}'; scope text; gname text;
begin
  perform fn_require_cap('invoice.issue');
  if p ? 'invoice_id' and nullif(p->>'invoice_id', '') is not null then
    select * into inv from invoices where id = (p->>'invoice_id')::uuid;
    if not found then raise exception 'NOT_FOUND'; end if;
    select * into r from reservations where id = inv.reservation_id;
    scope := inv.scope;
    if scope = 'period' then pf := coalesce(pf, inv.period_from); pt := coalesce(pt, inv.period_to); else pf := null; pt := null; end if;
  else
    select * into r from reservations where id = (p->>'reservation_id')::uuid;
    if not found then raise exception 'RESERVATION_NOT_FOUND'; end if;
    if (pf is null) <> (pt is null) then raise exception 'VALIDATION: period'; end if;
    scope := case when pf is null then 'remaining' else 'period' end;
  end if;
  perform fn_require_branch(r.branch_id);
  if scope = 'period' then
    if pt <= pf then problems := array_append(problems, 'نهاية الفترة يجب أن تكون بعد بدايتها');
    elsif exists (select 1 from invoices i where i.reservation_id = r.id and i.status = 'issued' and i.doc_kind = 'invoice' and not exists (select 1 from invoices cn where cn.credit_note_of = i.id) and i.scope = 'period'
                                           and (inv.id is null or i.id <> inv.id) and i.period_from < pt and pf < i.period_to) then
      problems := array_append(problems, 'فاتورة أخرى لهذا الحجز تغطي جزءًا من الفترة');
    end if;
  end if;
  if coalesce(array_length(problems, 1), 0) = 0 then
    select coalesce(jsonb_agg(jsonb_build_object('charge_id', s.charge_id, 'kind', s.kind, 'description', s.description, 'quantity', s.quantity,
                                                 'unit_price_halalas', s.unit_price_halalas, 'total_halalas', s.total_halalas,
                                                 'invoiced_halalas', s.invoiced_halalas, 'amount_halalas', s.share_halalas,
                                                 'service_from', s.service_from, 'service_to', s.service_to) order by s.created_at, s.kind = 'tax', s.charge_id), '[]'::jsonb),
           coalesce(sum(s.share_halalas) filter (where s.kind <> 'tax'), 0), coalesce(sum(s.share_halalas) filter (where s.kind = 'tax'), 0), count(*)
      into lines, sub, tax, n
      from fn_invoice_shares(r.id, case when scope = 'period' then pf end, case when scope = 'period' then pt end, inv.id) s;
    if n = 0 then problems := array_append(problems, 'لا شيء لم يُفوتر في هذه الفترة');
    elsif sub + tax <= 0 then problems := array_append(problems, 'ما بقي يخفّض الفاتورة فقط؛ يُضاف إلى فاتورة صادرة بتعديلها'); end if;
  end if;
  select full_name into gname from reservation_guests where reservation_id = r.id and is_primary limit 1;
  return jsonb_build_object('ok', coalesce(array_length(problems, 1), 0) = 0, 'problems', to_jsonb(problems), 'scope', scope, 'from', pf, 'to', pt,
                            'lines', coalesce(lines, '[]'::jsonb), 'subtotal_halalas', coalesce(sub, 0), 'tax_halalas', coalesce(tax, 0),
                            'total_halalas', coalesce(sub, 0) + coalesce(tax, 0),
                            'reservation', jsonb_build_object('id', r.id, 'internal_ref', r.internal_ref, 'external_ref', r.external_ref, 'guest', gname,
                                                              'check_in', r.check_in, 'check_out', r.check_out, 'status', r.status),
                            'uninvoiced_halalas', fn_uninvoiced_value(r.id));
end $function$;

-- public.fn_staff_issue_invoice(jsonb)
CREATE OR REPLACE FUNCTION public.fn_staff_issue_invoice(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r reservations%rowtype; pf date := nullif(p->>'from', '')::date; pt date := nullif(p->>'to', '')::date; inv invoices%rowtype;
begin
  perform fn_require_cap('invoice.issue');
  if (pf is null) <> (pt is null) then raise exception 'VALIDATION: period'; end if;
  select * into r from reservations where id = (p->>'reservation_id')::uuid for update;
  if not found then raise exception 'RESERVATION_NOT_FOUND'; end if;
  perform fn_require_branch(r.branch_id);
  -- a period that overlaps another invoice is the first thing to say
  if pf is not null then
    if pt <= pf then raise exception 'VALIDATION: period'; end if;
    if exists (select 1 from invoices i where i.reservation_id = r.id and i.status = 'issued' and i.doc_kind = 'invoice' and not exists (select 1 from invoices cn where cn.credit_note_of = i.id) and i.scope = 'period' and i.period_from < pt and pf < i.period_to) then
      raise exception 'INVOICE_PERIOD_OVERLAP: another invoice of this stay covers part of the period';
    end if;
  end if;
  if pf is not null and (select coalesce(sum(share_halalas), 0) from fn_invoice_shares(r.id, pf, pt)) <= 0
     or pf is null and (select coalesce(sum(share_halalas), 0) from fn_invoice_shares(r.id, null, null)) <= 0 then
    -- nothing, or only lines that lower the bill: those go into an existing invoice by editing it
    if exists (select 1 from fn_invoice_shares(r.id, pf, pt)) then raise exception 'INVOICE_NOT_POSITIVE'; end if;
    raise exception 'NOTHING_TO_INVOICE';
  end if;
  inv := fn_issue_invoice(r.id, case when pf is null then 'remaining' else 'period' end, pf, pt, 'manual', p->'bill_to');
  return jsonb_build_object('ok', true, 'id', inv.id, 'number', inv.number, 'total_halalas', inv.total_halalas, 'period_from', inv.period_from,
                            'period_to', inv.period_to, 'scope', inv.scope, 'line_count', jsonb_array_length(inv.snapshot->'lines'),
                            'charge_count', jsonb_array_length(inv.snapshot->'lines'));
end $function$;

-- public.fn_uninvoiced_value(uuid)
CREATE OR REPLACE FUNCTION public.fn_uninvoiced_value(p_reservation uuid)
 RETURNS bigint
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select (select coalesce(sum(total_halalas), 0) from reservation_charges where reservation_id = p_reservation)
       - (select coalesce(sum(total_halalas), 0) from invoices i where i.reservation_id = p_reservation and i.status = 'issued' and i.doc_kind = 'invoice' and not exists (select 1 from invoices cn where cn.credit_note_of = i.id));
$function$;

-- public.fn_reservation_detail__impl(uuid)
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
                       where i.reservation_id = r.id and i.status = 'issued' and i.doc_kind = 'invoice' and not exists (select 1 from invoices cn where cn.credit_note_of = i.id) and (l->>'charge_id')::uuid = c.id), 0)) order by c.created_at), '[]'::jsonb)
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
                      'doc_kind', i.doc_kind, 'credit_note_of', i.credit_note_of, 'replaces_invoice_id', i.replaces_invoice_id, 'credited', exists (select 1 from invoices cn where cn.credit_note_of = i.id), 'cancelled_at', i.cancelled_at, 'cancel_reason', i.cancel_reason,
                      'period_from', i.period_from, 'period_to', i.period_to, 'bill_to', i.bill_to, 'lines', i.snapshot->'lines', 'versions', i.versions)
                    order by i.issued_at), '[]'::jsonb) from invoices i where i.reservation_id = r.id) end,
    'invoicing', case when fn_sees_money() then jsonb_build_object('uninvoiced_halalas', fn_uninvoiced_value(r.id)) end,
    'finance', case when fn_sees_money() then fn_reservation_finance_internal(r.id) end,
    'history', case when fn_has_role('owner','manager','supervisor') then (select coalesce(jsonb_agg(jsonb_build_object('action', e.action, 'at', e.created_at, 'actor', (select full_name from staff_profiles where id = e.actor_id), 'details', case when fn_history_details_allowed(true) then e.details else jsonb_build_object('reason', e.details->'reason') end) order by e.created_at desc), '[]'::jsonb)
                from (select * from audit_events where entity_id = r.id order by created_at desc limit 50) e) end
  ) end
  from reservations r where r.id = p_reservation;
$function$;


-- ---------------------------------------------------------------- immutability
-- An invoice row, once written, does not change. Two writes are allowed: the e-invoicing reference set once from null, and
-- the existing plain cancellation (an issued invoice that has no credit note becomes cancelled: only status, cancelled_at,
-- cancelled_by and cancel_reason change). Once cancelled or credited a row is frozen.
create or replace function fn_trg_invoice_immutable() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (to_jsonb(new) - 'e_invoice_ref') is not distinct from (to_jsonb(old) - 'e_invoice_ref')
     and (old.e_invoice_ref is null or new.e_invoice_ref is not distinct from old.e_invoice_ref) then
    return new;
  end if;
  -- the plain cancellation, as before: issued invoice, status to cancelled, nothing else but its cancellation columns
  if old.status = 'issued' and old.doc_kind = 'invoice' and new.status = 'cancelled' and new.cancelled_at is not null and new.cancelled_by is not null
     and coalesce(trim(new.cancel_reason), '') <> ''
     and (to_jsonb(new) - 'status' - 'cancelled_at' - 'cancelled_by' - 'cancel_reason') is not distinct from (to_jsonb(old) - 'status' - 'cancelled_at' - 'cancelled_by' - 'cancel_reason')
     and not exists (select 1 from invoices c where c.credit_note_of = old.id) then
    return new;
  end if;
  raise exception 'ISSUED_DOCUMENT_IMMUTABLE: an invoice or credit note is never changed after it is written';
end $$;
revoke all on function fn_trg_invoice_immutable() from public, anon, authenticated;
drop trigger if exists zz_invoice_immutable on public.invoices;
create trigger zz_invoice_immutable before update on public.invoices for each row execute function fn_trg_invoice_immutable();
alter table public.invoices enable always trigger zz_invoice_immutable;

-- ---------------------------------------------------------------- the old in-place routes refuse an issued invoice
create or replace function fn_staff_edit_invoice(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare inv invoices%rowtype; r reservations%rowtype;
begin
  perform fn_require_cap('invoice.edit');
  if nullif(trim(coalesce(p->>'reason', '')), '') is null then raise exception 'VALIDATION: reason'; end if;
  select * into inv from invoices where id = (p->>'invoice_id')::uuid;
  if not found then raise exception 'NOT_FOUND'; end if;
  select * into r from reservations where id = inv.reservation_id;
  perform fn_require_branch(inv.branch_id);
  if inv.status <> 'issued' or inv.doc_kind <> 'invoice' then raise exception 'INVOICE_STATUS_INVALID'; end if;
  raise exception 'ISSUED_USE_CORRECTION: an issued invoice is not edited; use fn_staff_correct_invoice (credit note and replacement)';
end $$;
revoke all on function fn_staff_edit_invoice(jsonb) from public, anon;
grant execute on function fn_staff_edit_invoice(jsonb) to authenticated;

-- (fn_cancel_invoice__impl: the plain cancellation of an invoice that was NOT corrected is left exactly as in develop 49cb24c; that policy is
-- not decided here. It only gains one guard, above in this file: an invoice that already has a credit note is not cancelled as well.)

-- ---------------------------------------------------------------- the correction
create or replace function fn_staff_correct_invoice(p jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare inv invoices%rowtype; r reservations%rowtype; cn invoices%rowtype; rep invoices%rowtype;
        reason text := nullif(trim(coalesce(p->>'reason', '')), ''); pf date; pt date; bt jsonb;
        lines jsonb; sub bigint; tax bigint; n int; old_lines jsonb; new_lines jsonb;
        recompute boolean := coalesce((p->>'recompute')::boolean, false) or nullif(p->>'from', '') is not null or nullif(p->>'to', '') is not null;
begin
  -- the correction contains a credit note, so it needs the authority of the credit note (owner or manager, the payments page right)
  -- AND the old edit capability: never wider than either of the two routes it replaces
  -- Authority (LOCAL CANDIDATE, pending the policy decision): the correction contains a cancellation of an issued voucher.
  -- Individual mode (fn_user_access_mode(), an ENABLED page-access row; a disabled row is legacy): the delegated page action decides, /staff/payments delete, no stored-role test.
  -- Legacy mode (no row): the role template owner/manager (the credit-note and cancel route role), the page gate falls back to true.
  -- The owner always passes. A legacy supervisor or finance user is refused: the old edit route allowed them, this one does not.
  if fn_current_role() = 'owner' then null;
  elsif fn_user_access_mode() = 'individual' then
    perform fn_require_user_page('/staff/payments', 'delete');
  elsif fn_user_access_mode() = 'legacy' then
    perform fn_require_role('owner', 'manager');
  else
    raise exception 'FORBIDDEN: active staff required' using errcode = '42501';
  end if;
  if reason is null then raise exception 'VALIDATION: reason'; end if;
  select * into inv from invoices where id = (p->>'invoice_id')::uuid;
  if not found then raise exception 'NOT_FOUND'; end if;
  select * into r from reservations where id = inv.reservation_id for update;      -- the stay first, as every money operation
  perform fn_require_branch(inv.branch_id);
  select * into inv from invoices where id = inv.id for update;
  if inv.status <> 'issued' or inv.doc_kind <> 'invoice' then raise exception 'INVOICE_STATUS_INVALID'; end if;
  if exists (select 1 from invoices x where x.credit_note_of = inv.id) then raise exception 'INVOICE_ALREADY_CORRECTED'; end if;
  pf := inv.period_from; pt := inv.period_to;
  if inv.scope = 'period' then
    pf := coalesce(nullif(p->>'from', '')::date, inv.period_from); pt := coalesce(nullif(p->>'to', '')::date, inv.period_to);
    if pt <= pf then raise exception 'VALIDATION: period'; end if;
    if exists (select 1 from invoices i where i.reservation_id = r.id and i.scope = 'period' and i.id <> inv.id
                 and i.status = 'issued' and i.doc_kind = 'invoice' and not exists (select 1 from invoices cx where cx.credit_note_of = i.id)
                 and i.period_from < pt and pf < i.period_to) then
      raise exception 'INVOICE_PERIOD_OVERLAP: another invoice of this stay covers part of the period';
    end if;
  end if;
  bt := inv.bill_to;
  if jsonb_typeof(p->'bill_to') = 'object' then
    if p->'bill_to' ? 'name' then bt := bt || jsonb_build_object('name', nullif(trim(coalesce(p->'bill_to'->>'name', '')), '')); end if;
    if p->'bill_to' ? 'note' then bt := bt || jsonb_build_object('note', nullif(trim(coalesce(p->'bill_to'->>'note', '')), '')); end if;
    bt := jsonb_strip_nulls(bt);
    if coalesce(bt->>'name', '') = '' then raise exception 'VALIDATION: bill_to_name'; end if;
  end if;
  -- the replacement is a copy of the original (same lines and totals) unless a recompute is asked for (a period given, or recompute = true):
  -- then it carries what the stay owes now, the shares not held by any OTHER live invoice (the original is excluded)
  if not recompute then
    lines := inv.snapshot->'lines'; sub := inv.subtotal_halalas; tax := inv.tax_halalas; n := jsonb_array_length(lines);
  else
  select coalesce(jsonb_agg(jsonb_build_object('charge_id', s.charge_id, 'kind', s.kind, 'description', s.description, 'quantity', s.quantity,
                                               'unit_price_halalas', s.unit_price_halalas, 'total_halalas', s.total_halalas,
                                               'amount_halalas', s.share_halalas, 'service_from', s.service_from, 'service_to', s.service_to)
                            order by s.created_at, s.kind = 'tax', s.charge_id), '[]'::jsonb),
         coalesce(sum(s.share_halalas) filter (where s.kind <> 'tax'), 0), coalesce(sum(s.share_halalas) filter (where s.kind = 'tax'), 0), count(*)
    into lines, sub, tax, n
    from fn_invoice_shares(r.id, case when inv.scope = 'period' then pf end, case when inv.scope = 'period' then pt end, inv.id) s;
  if n = 0 then raise exception 'NOTHING_TO_INVOICE'; end if;
  if sub + tax <= 0 then raise exception 'INVOICE_NOT_POSITIVE'; end if;
  end if;
  select coalesce(jsonb_agg(jsonb_build_array(x->>'charge_id', x->>'amount_halalas') order by x->>'charge_id'), '[]'::jsonb) into old_lines from jsonb_array_elements(inv.snapshot->'lines') x;
  select coalesce(jsonb_agg(jsonb_build_array(x->>'charge_id', x->>'amount_halalas') order by x->>'charge_id'), '[]'::jsonb) into new_lines from jsonb_array_elements(lines) x;
  if old_lines = new_lines and pf is not distinct from inv.period_from and pt is not distinct from inv.period_to and bt = inv.bill_to then
    return jsonb_build_object('ok', true, 'unchanged', true, 'id', inv.id, 'number', inv.number);
  end if;
  -- 1. the credit note: the full amounts of the original, linked to it
  insert into invoices(organization_id, branch_id, reservation_id, number, period_from, period_to, scope, origin, bill_to, snapshot,
                       subtotal_halalas, tax_halalas, total_halalas, issued_by, updated_by, doc_kind, credit_note_of, e_invoice_ref)
  values (inv.organization_id, inv.branch_id, inv.reservation_id, fn_next_document_number(inv.organization_id, 'invoice', 'INV'),
          inv.period_from, inv.period_to, inv.scope, 'credit_note', inv.bill_to, inv.snapshot,
          inv.subtotal_halalas, inv.tax_halalas, inv.total_halalas, fn_staff_id(), fn_staff_id(), 'credit_note', inv.id, inv.e_invoice_ref)
  returning * into cn;
  -- 2. the replacement: a new number, linked to the original
  insert into invoices(organization_id, branch_id, reservation_id, number, period_from, period_to, scope, origin, bill_to, snapshot,
                       subtotal_halalas, tax_halalas, total_halalas, issued_by, updated_by, replaces_invoice_id)
  values (inv.organization_id, inv.branch_id, inv.reservation_id, fn_next_document_number(inv.organization_id, 'invoice', 'INV'),
          pf, pt, inv.scope, inv.origin, bt,
          inv.snapshot || jsonb_build_object('lines', lines, 'bill_to', bt,
                                             'period', jsonb_build_object('from', pf, 'to', pt, 'scope', inv.scope, 'requested', inv.scope = 'period'),
                                             'charge_ids', (select coalesce(jsonb_agg(x->'charge_id'), '[]'::jsonb) from jsonb_array_elements(lines) x),
                                             'replaces', jsonb_build_object('invoice_id', inv.id, 'number', inv.number, 'credit_note_number', cn.number)),
          sub, tax, sub + tax, fn_staff_id(), fn_staff_id(), inv.id)
  returning * into rep;
  perform fn_sync_invoice_markers(r.id);
  perform fn_add_review_item(inv.branch_id, 'invoice_corrected', 'invoice', rep.id, r.id,
    'تصحيح الفاتورة ' || inv.number || ': إشعار دائن ' || cn.number || ' وفاتورة بديلة ' || rep.number, reason,
    jsonb_build_object('number', inv.number, 'credit_note_number', cn.number, 'replacement_number', rep.number,
                       'before_total_halalas', inv.total_halalas, 'after_total_halalas', rep.total_halalas));
  perform fn_audit_change(inv.branch_id, 'invoice.credit_note', 'invoice', cn.id,
    jsonb_build_object('number', inv.number, 'e_invoice_ref', inv.e_invoice_ref),
    jsonb_build_object('credit_note_number', cn.number, 'total_halalas', cn.total_halalas), reason);
  perform fn_audit_change(inv.branch_id, 'invoice.corrected', 'invoice', rep.id,
    jsonb_build_object('number', inv.number, 'total_halalas', inv.total_halalas, 'period_from', inv.period_from, 'period_to', inv.period_to, 'bill_to', inv.bill_to),
    jsonb_build_object('number', rep.number, 'credit_note_number', cn.number, 'total_halalas', rep.total_halalas, 'period_from', pf, 'period_to', pt, 'bill_to', bt), reason);
  return jsonb_build_object('ok', true, 'unchanged', false, 'original_id', inv.id, 'original_number', inv.number,
                            'credit_note_id', cn.id, 'credit_note_number', cn.number,
                            'id', rep.id, 'number', rep.number, 'total_halalas', rep.total_halalas);
end $$;
revoke all on function fn_staff_correct_invoice(jsonb) from public, anon;
grant execute on function fn_staff_correct_invoice(jsonb) to authenticated;

-- the log reads the two new audit actions in Arabic (src/lib/auditLabels.ts carries the same lines; tests/unit/audit_labels.test.ts diffs them)
create or replace function fn_audit_invoice_correction_label(p_action text) returns text
language sql immutable set search_path = public as $$
  select case p_action
      when 'invoice.credit_note' then 'إصدار إشعار دائن لفاتورة'
      when 'invoice.corrected' then 'تصحيح فاتورة بإشعار دائن وفاتورة بديلة'
      else null
    end;
$$;
revoke all on function fn_audit_invoice_correction_label(text) from public, anon;
grant execute on function fn_audit_invoice_correction_label(text) to authenticated, service_role;

-- fn_audit_action_label asks it after the stay restrictions (0158's way: one line added to the definition in force, once)
do $$
declare fn oid; def text; n int;
        old_p constant text := $a$    fn_audit_restriction_label(p_action),$a$;
        new_p constant text := $b$    fn_audit_restriction_label(p_action),
    fn_audit_invoice_correction_label(p_action),$b$;
begin
  select p.oid into fn from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = 'fn_audit_action_label';
  def := pg_get_functiondef(fn);
  if position('fn_audit_invoice_correction_label(p_action)' in def) > 0 then return; end if;
  n := (length(def) - length(replace(def, old_p, ''))) / length(old_p);
  if n <> 1 then raise exception '0166: the restriction line of fn_audit_action_label was found % times, not once', n; end if;
  execute replace(def, old_p, new_p);
end $$;

-- ---------------------------------------------------------------------------------------------------------------------
-- A correction chain (original, credit note, replacement, and onwards) is never left in part (found by the finance review of
-- the first version: the data purge could delete the newer documents of a chain and keep the original with its credit note,
-- with no replacement and no live invoice). Two layers:
--  1. the purge keeps a document whose chain neighbour stays, so a chain is purged whole or not at all (the stay then keeps its
--     record too, as it does for any money that stays);
--  2. a deferred constraint trigger refuses, at commit, any delete of a credit note or replacement whose original (or the document
--     it replaces) survives; the foreign keys refuse the other direction. Every other delete path (direct, cascade, or an operator's) meets it.
--     The delete of a whole chain, of a whole hotel, passes: nothing of the chain survives. It is ENABLE ALWAYS, like the
--     immutability trigger.
create or replace function fn_invoice_chain_guard() returns trigger
language plpgsql security definer set search_path = public as $$
declare p uuid;
begin
  -- a document of a chain (credit note or replacement) cannot be deleted while the document it points to stays. The foreign keys
  -- already refuse the other direction (a document cannot be deleted while another still points to it), so together: a chain is
  -- removed whole or not at all, in one statement or many, as long as it is whole at commit.
  foreach p in array array[old.credit_note_of, old.replaces_invoice_id] loop
    if p is not null and exists (select 1 from invoices where id = p) then
      raise exception 'INVOICE_CHAIN_PARTIAL' using errcode = '23514', detail = 'a correction chain is removed whole or not at all';
    end if;
  end loop;
  return null;
end $$;
revoke all on function fn_invoice_chain_guard() from public, anon, authenticated;
drop trigger if exists zz_invoice_chain_guard on invoices;
create constraint trigger zz_invoice_chain_guard after delete on invoices deferrable initially deferred
  for each row execute function fn_invoice_chain_guard();
alter table invoices enable always trigger zz_invoice_chain_guard;

-- the purge: one block added to the definition in force (0088's), once
do $$
declare fn oid; def text; n int;
        old_p constant text := $a$    delete from _purge_payments pp where exists$a$;
        new_p constant text := $b$    -- 0166: a correction chain is purged whole or not at all (a document whose chain neighbour stays, stays)
    loop
      delete from _purge_invoices pi where exists (
        select 1 from invoices a join invoices b on (b.credit_note_of = a.id or b.replaces_invoice_id = a.id)
        where (a.id = pi.id and b.id not in (select id from _purge_invoices)) or (b.id = pi.id and a.id not in (select id from _purge_invoices)));
      get diagnostics n = row_count;
      exit when n = 0;
    end loop;
    delete from _purge_payments pp where exists$b$;
begin
  select p.oid into fn from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = 'fn_purge_run';
  def := pg_get_functiondef(fn);
  if position('0166: a correction chain is purged' in def) > 0 then return; end if;
  n := (length(def) - length(replace(def, old_p, ''))) / length(old_p);
  if n <> 1 then raise exception '0166: the payments line of fn_purge_run was found % times, not once', n; end if;
  execute replace(def, old_p, new_p);
end $$;

-- the capability usage list (fn_capability_catalog, 0044's) counts the two new invoice actions under the invoices capability: one array edited
-- in the definition in force, once
do $$
declare fn oid; def text; n int;
        old_p constant text := $a$array['invoice.issued', 'invoice.edited', 'invoice.cancelled']$a$;
        new_p constant text := $b$array['invoice.issued', 'invoice.edited', 'invoice.cancelled', 'invoice.credit_note', 'invoice.corrected']$b$;
begin
  select p.oid into fn from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname = 'fn_capability_catalog';
  def := pg_get_functiondef(fn);
  if position('invoice.corrected' in def) > 0 then return; end if;
  n := (length(def) - length(replace(def, old_p, ''))) / length(old_p);
  if n <> 1 then raise exception '0166: the invoices row of fn_capability_catalog was found % times, not once', n; end if;
  execute replace(def, old_p, new_p);
end $$;

