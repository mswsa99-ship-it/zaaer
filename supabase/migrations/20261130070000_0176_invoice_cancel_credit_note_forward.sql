-- 0176 forward correction for already-applied 0166. Cancellation creates linked credit note only.
-- Rehearse on a hosted-identical copy; exact preimages below stop unknown code.
do $$ begin
 if md5(pg_get_functiondef('public.fn_cancel_invoice__impl(uuid,text)'::regprocedure))<>'7cece2a502c7ea31fbcef0a01b61e873' then raise exception '0176 unexpected preimage: fn_cancel_invoice__impl(uuid,text)';end if;
 if md5(pg_get_functiondef('public.fn_trg_invoice_immutable()'::regprocedure))<>'7c3579d542040e91edb961527e4e9340' then raise exception '0176 unexpected preimage: fn_trg_invoice_immutable()';end if;
 if md5(pg_get_functiondef('public.fn_staff_correct_invoice(jsonb)'::regprocedure))<>'f897838bdf5fc8ed8c05f8f24d60d195' then raise exception '0176 unexpected preimage: fn_staff_correct_invoice(jsonb)';end if;
end $$;
CREATE OR REPLACE FUNCTION public.fn_cancel_invoice__impl(p_invoice uuid, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare inv invoices%rowtype; r reservations%rowtype; cn invoices%rowtype;
begin
  -- Same authority as the correction (owner decision, 30 Nov 2026): the payments delete permission governs both. The owner always passes.
  -- Individual mode: the delegated /staff/payments delete decides, no stored-role test. Legacy mode: owner or manager.
  if fn_current_role() = 'owner' then null;
  elsif fn_user_access_mode() = 'individual' then
    perform fn_require_user_page('/staff/payments', 'delete');
  elsif fn_user_access_mode() = 'legacy' then
    perform fn_require_role('owner', 'manager');
  else
    raise exception 'FORBIDDEN: active staff required' using errcode = '42501';
  end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'VALIDATION: reason'; end if;
  select * into inv from invoices where id=p_invoice;
  if not found then raise exception 'NOT_FOUND'; end if;
  select * into r from reservations where id=inv.reservation_id for update;
  perform fn_require_branch(inv.branch_id);
  select * into inv from invoices where id=p_invoice for update;
  if inv.status<>'issued' or inv.doc_kind<>'invoice' then raise exception 'INVOICE_STATUS_INVALID'; end if;
  if exists(select 1 from invoices where credit_note_of=inv.id) then raise exception 'INVOICE_ALREADY_CORRECTED'; end if;
  insert into invoices(organization_id,branch_id,reservation_id,number,period_from,period_to,scope,origin,bill_to,snapshot,
    subtotal_halalas,tax_halalas,total_halalas,issued_by,updated_by,doc_kind,credit_note_of,e_invoice_ref)
  values(inv.organization_id,inv.branch_id,inv.reservation_id,fn_next_document_number(inv.organization_id,'invoice','INV'),
    inv.period_from,inv.period_to,inv.scope,'credit_note',inv.bill_to,inv.snapshot,
    inv.subtotal_halalas,inv.tax_halalas,inv.total_halalas,fn_staff_id(),fn_staff_id(),'credit_note',inv.id,null) returning * into cn;
  perform fn_sync_invoice_markers(r.id);
  perform fn_add_review_item(inv.branch_id,'invoice_cancelled','invoice',inv.id,r.id,'إلغاء الفاتورة '||inv.number,p_reason,
    jsonb_build_object('number',inv.number,'credit_note_number',cn.number,'total_halalas',inv.total_halalas));
  perform fn_audit_change(inv.branch_id,'invoice.credit_note','invoice',cn.id,jsonb_build_object('number',inv.number),jsonb_build_object('credit_note_number',cn.number,'total_halalas',cn.total_halalas),p_reason);
  perform fn_audit_change(inv.branch_id,'invoice.cancelled','invoice',inv.id,null,jsonb_build_object('credit_note_id',cn.id,'replacement',false),p_reason);
  return jsonb_build_object('ok',true,'credit_note_id',cn.id,'credit_note_number',cn.number,'replacement',false);
end $function$

;
CREATE OR REPLACE FUNCTION public.fn_trg_invoice_immutable()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if (to_jsonb(new) - 'e_invoice_ref') is not distinct from (to_jsonb(old) - 'e_invoice_ref')
     and (old.e_invoice_ref is null or new.e_invoice_ref is not distinct from old.e_invoice_ref) then
    return new;
  end if;
  raise exception 'ISSUED_DOCUMENT_IMMUTABLE: an invoice or credit note is never changed after it is written';
end $function$

;
CREATE OR REPLACE FUNCTION public.fn_staff_correct_invoice(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare inv invoices%rowtype; r reservations%rowtype; cn invoices%rowtype; rep invoices%rowtype;
        reason text := nullif(trim(coalesce(p->>'reason', '')), ''); pf date; pt date; bt jsonb;
        lines jsonb; sub bigint; tax bigint; n int; old_lines jsonb; new_lines jsonb;
        recompute boolean := coalesce((p->>'recompute')::boolean, false) or nullif(p->>'from', '') is not null or nullif(p->>'to', '') is not null;
begin
  -- the correction contains a credit note, so it needs the authority of the credit note (owner or manager, the payments page right)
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
          inv.subtotal_halalas, inv.tax_halalas, inv.total_halalas, fn_staff_id(), fn_staff_id(), 'credit_note', inv.id, null)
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
end $function$

;
