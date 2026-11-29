-- 0160 (LOCAL DRAFT, NOT APPLIED): fn_bank_convert needs the EDIT action on the bank page, like bank assign/match/reparse/unmatch (0124).
-- User decision 2026-11-29 01:23:27 (WhatsApp, "نعم" to: convert a bank movement to an expense only for an owner of the "edit" permission, not "add" alone).
-- One extra line right after the capability check; every other check and the whole body are unchanged (taken from the candidate's current definition).
-- Owner and legacy accounts: fn_can_write falls to the role matrix, the same answer as fn_require_cap, so no change. Individual accounts: page view + the exact edit grant.
-- CREATE OR REPLACE keeps the existing grants (authenticated only; not anon, not public).
begin;

CREATE OR REPLACE FUNCTION public.fn_bank_convert(p_movement uuid, p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v bank_movements%rowtype; cat expense_categories%rowtype; v_desc text := nullif(btrim(coalesce(p->>'description', '')), ''); x expense_vouchers%rowtype;
        v_as text; m uuid := gen_random_uuid(); je uuid; d date; d0 date; acc uuid;
begin
  perform fn_require_cap('bank.manage');
  if not fn_can_write('bank.manage', 'edit') then raise exception 'FORBIDDEN: bank.manage write' using errcode = '42501'; end if;
  select * into v from bank_movements where id = p_movement and organization_id = fn_user_org_id() for update;
  if not found then raise exception 'NOT_FOUND'; end if;
  if v.status <> 'pending' then raise exception 'VALIDATION: movement_used'; end if;
  if v.cash_account_id is null then raise exception 'VALIDATION: movement_unassigned'; end if;
  perform fn_require_branch(v.branch_id);
  if exists (select 1 from cash_accounts where id = v.cash_account_id and archived_at is not null) then raise exception 'VALIDATION: account_archived'; end if;
  v_as := coalesce(nullif(p->>'as', ''), case when v.direction = 'out' then 'expense' else 'income' end);
  if not ((v.direction = 'out' and v_as in ('expense', 'fees')) or (v.direction = 'in' and v_as = 'income')) then raise exception 'VALIDATION: convert_as'; end if;
  -- fees say what they are; an expense and an income are described
  if v_desc is null and v_as = 'fees' then v_desc := case when v.kind = 'pos_fee' then 'رسوم نقاط البيع' else 'رسوم بنكية' end; end if;
  if v_desc is null or char_length(v_desc) > 300 then raise exception 'VALIDATION: description'; end if;
  -- the movement's day while its month is open, otherwise today
  d0 := fn_branch_date(v.branch_id, v.occurred_at); d := fn_bank_entry_date(v.id);
  insert into bank_matches(id, organization_id, movement_id, kind, reason, created_by) values (m, v.organization_id, v.id, 'convert', v_desc, fn_staff_id());
  update bank_movements set status = 'converted' where id = v.id;
  if v_as = 'expense' then
    if coalesce(p->>'category_id', '') !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' then raise exception 'VALIDATION: category'; end if;
    select * into cat from expense_categories where id = (p->>'category_id')::uuid and organization_id = v.organization_id and is_active;
    if not found then raise exception 'VALIDATION: category'; end if;
    insert into expense_vouchers(organization_id, branch_id, number, account_id, category_id, amount_halalas, occurred_at, payee, description, reference, created_by)
    values (v.organization_id, v.branch_id, fn_next_document_number(v.organization_id, 'expense', 'EXP'), v.cash_account_id, cat.id, v.amount_halalas,
            case when d = d0 then v.occurred_at when d = fn_branch_today(v.branch_id) then now()
                 else (d::timestamp + interval '12 hours') at time zone coalesce((select timezone from branches where id = v.branch_id), 'Asia/Riyadh') end,
            null, v_desc, coalesce(v.reference, 'حركة بنكية'), fn_staff_id())
    returning * into x;
    insert into bank_match_items(organization_id, match_id, target_type, target_id, amount_halalas) values (v.organization_id, m, 'expense', x.id, v.amount_halalas);
    perform fn_audit_change(v.branch_id, 'expense.created', 'expense_voucher', x.id, null, jsonb_build_object('number', x.number, 'amount_halalas', x.amount_halalas, 'from', 'bank_movement'), v_desc);
  else
    acc := fn_gl_for_cash(v.cash_account_id);
    je := fn_gl_post(v.organization_id, v.branch_id, d, 'bank_movement', v.id, 'convert:' || m::text,
                     case when v_as = 'fees' then 'رسوم بنكية من حركة: ' else 'إيراد من حركة بنكية: ' end || v_desc,
                     case when v_as = 'fees' then
                       jsonb_build_array(jsonb_build_object('account_id', fn_gl_system(v.organization_id, 'bank_fees'), 'debit', v.amount_halalas),
                                         jsonb_build_object('account_id', acc, 'credit', v.amount_halalas))
                     else
                       jsonb_build_array(jsonb_build_object('account_id', acc, 'debit', v.amount_halalas),
                                         jsonb_build_object('account_id', fn_gl_system(v.organization_id, 'other_income'), 'credit', v.amount_halalas)) end);
    insert into bank_match_items(organization_id, match_id, target_type, target_id, amount_halalas) values (v.organization_id, m, 'journal', je, v.amount_halalas);
  end if;
  perform fn_audit_change(v.branch_id, 'bank_movement.converted', 'bank_movement', v.id, null,
                          jsonb_build_object('as', v_as, 'direction', v.direction, 'amount_halalas', v.amount_halalas, 'expense', x.number), v_desc);
  return jsonb_build_object('ok', true, 'match_id', m, 'as', v_as, 'expense_id', x.id, 'expense_number', x.number);
end $function$;

commit;
