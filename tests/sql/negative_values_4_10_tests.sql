-- 4.10 server-side negative-value tests (DRAFT: needs the negative_value guard migration applied first)
-- (was: probe) (candidate eb6902bc). Synthetic DB only; whole script is rolled back.
-- Each case: CONTROL call with a valid positive value must succeed, then the same call with a negative value must be refused.
-- Verdicts: OK = control ok and negative refused; GAP = negative accepted; INCONCLUSIVE = control failed (fix the payload).
-- Run after tests/sql/run.sh on the same database (uses its org 00..01, branch 00..010, owner a0000000-...-001).
\set ON_ERROR_STOP off
begin;
create temp table neg_res(name text, verdict text, detail text);
grant all on neg_res to public;
create temp table ng_ids(k text primary key, v text);
grant all on ng_ids to public;
insert into ng_ids select 'branch', '00000000-0000-0000-0000-000000000010';
insert into ng_ids select 'cat', id::text from room_categories where branch_id = '00000000-0000-0000-0000-000000000010' and archived_at is null order by id limit 1;
insert into ng_ids select 'room', id::text from rooms where branch_id = '00000000-0000-0000-0000-000000000010' and is_active order by id limit 1;
insert into ng_ids select 'pcat', id::text from product_categories where organization_id = (select organization_id from branches where id = '00000000-0000-0000-0000-000000000010') and is_active order by name limit 1;   -- the owner's org only (a random-uuid order picked another org's category)
insert into ng_ids select 'cash', id::text from cash_accounts where branch_id = '00000000-0000-0000-0000-000000000010' and kind = 'cash_box' and archived_at is null order by is_default desc limit 1;
insert into ng_ids select 'bank', id::text from cash_accounts where branch_id = '00000000-0000-0000-0000-000000000010' and kind = 'bank_account' and archived_at is null order by is_default desc limit 1;
insert into ng_ids select 'excat', id::text from expense_categories where is_active order by name limit 1;
insert into ng_ids select 'src', id::text from booking_sources where kind = 'direct' and is_active and archived_at is null order by name limit 1;
insert into ng_ids select 'bn', name_ar from branches where id = '00000000-0000-0000-0000-000000000010';
create or replace function ng_probe(p_name text, p_ok_sql text, p_neg_sql text) returns void language plpgsql as $$
declare c text; n text;
begin
  begin execute p_ok_sql; raise exception 'SENTINEL_OK'; exception when others then c := sqlerrm; end;
  begin execute p_neg_sql; raise exception 'SENTINEL_OK'; exception when others then n := sqlerrm; end;
  insert into neg_res values (p_name, case when c <> 'SENTINEL_OK' then 'INCONCLUSIVE' when n = 'SENTINEL_OK' then 'GAP' else 'OK' end,
    'control=' || left(c, 70) || ' | negative=' || left(n, 90));
end $$;
create or replace function ng_id(p text) returns text language sql security definer as $$ select v from ng_ids where k = p $$;
grant execute on function ng_probe(text, text, text), ng_id(text) to public;
select set_config('request.jwt.claim.sub', 'a0000000-0000-0000-0000-000000000001', false);
select set_config('request.jwt.claims', '{"sub":"a0000000-0000-0000-0000-000000000001","email":"owner@test.local"}', false);
set role authenticated;
-- room category (price, capacity)
select ng_probe('room_category.base_price', format($q$select fn_admin_upsert_room_category(jsonb_build_object('branch_id',%L,'name_ar','نوع سالب','base_capacity',2,'max_capacity',3,'base_price_halalas',30000,'min_nightly_halalas',10000))$q$, ng_id('branch')),
  format($q$select fn_admin_upsert_room_category(jsonb_build_object('branch_id',%L,'name_ar','نوع سالب','base_capacity',2,'max_capacity',3,'base_price_halalas',-30000,'min_nightly_halalas',10000))$q$, ng_id('branch')));
select ng_probe('room_category.capacity', format($q$select fn_admin_upsert_room_category(jsonb_build_object('branch_id',%L,'name_ar','نوع سالب ٢','base_capacity',2,'max_capacity',3,'base_price_halalas',30000,'min_nightly_halalas',10000))$q$, ng_id('branch')),
  format($q$select fn_admin_upsert_room_category(jsonb_build_object('branch_id',%L,'name_ar','نوع سالب ٢','base_capacity',-2,'max_capacity',-3,'base_price_halalas',30000,'min_nightly_halalas',10000))$q$, ng_id('branch')));
select ng_probe('room_category.min_nightly', format($q$select fn_admin_upsert_room_category(jsonb_build_object('branch_id',%L,'name_ar','نوع سالب ٣','base_capacity',2,'max_capacity',3,'base_price_halalas',30000,'min_nightly_halalas',10000))$q$, ng_id('branch')),
  format($q$select fn_admin_upsert_room_category(jsonb_build_object('branch_id',%L,'name_ar','نوع سالب ٣','base_capacity',2,'max_capacity',3,'base_price_halalas',30000,'min_nightly_halalas',-10000))$q$, ng_id('branch')));
-- branch default deposit
select ng_probe('branch.default_deposit', format($q$select fn_admin_upsert_branch(jsonb_build_object('id',%L,'name_ar',ng_id('bn'),'default_deposit_halalas',7000))$q$, ng_id('branch')),
  format($q$select fn_admin_upsert_branch(jsonb_build_object('id',%L,'name_ar',ng_id('bn'),'default_deposit_halalas',-7000))$q$, ng_id('branch')));
-- product / service price
select ng_probe('product.price', format($q$select fn_admin_upsert_product(jsonb_build_object('category_id',%L,'name','منتج سالب','price_halalas',1500))$q$, ng_id('pcat')),
  format($q$select fn_admin_upsert_product(jsonb_build_object('category_id',%L,'name','منتج سالب','price_halalas',-1500))$q$, ng_id('pcat')));
select ng_probe('service.price', format($q$select fn_admin_upsert_service(jsonb_build_object('branch_id',%L,'name_ar','خدمة سالبة','billing_unit','once','price_halalas',1500))$q$, ng_id('branch')),
  format($q$select fn_admin_upsert_service(jsonb_build_object('branch_id',%L,'name_ar','خدمة سالبة','billing_unit','once','price_halalas',-1500))$q$, ng_id('branch')));
-- AI settings numeric limits
select ng_probe('ai_settings.daily_request_limit', $q$select fn_admin_update_ai_settings(jsonb_build_object('daily_request_limit',100))$q$, $q$select fn_admin_update_ai_settings(jsonb_build_object('daily_request_limit',-100))$q$);
select ng_probe('ai_settings.per_session_message_limit', $q$select fn_admin_update_ai_settings(jsonb_build_object('per_session_message_limit',20))$q$, $q$select fn_admin_update_ai_settings(jsonb_build_object('per_session_message_limit',-20))$q$);
select ng_probe('ai_settings.daily_token_budget', $q$select fn_admin_update_ai_settings(jsonb_build_object('daily_token_budget',100000))$q$, $q$select fn_admin_update_ai_settings(jsonb_build_object('daily_token_budget',-100000))$q$);
-- POS settlement terminal total
-- reservation: nightly rate, discount, nights
select ng_probe('reservation.nightly_rate', format($q$select fn_staff_create_reservation(jsonb_build_object('source_id',ng_id('src'),'branch_id',%L,'category_id',%L,'room_id',%L,'check_in',(current_date+500)::text,'check_out',(current_date+502)::text,'guest_phone','0571230001','guest_name','سالب سالب','nightly_rate_halalas',20000))$q$, ng_id('branch'), ng_id('cat'), ng_id('room')),
  format($q$select fn_staff_create_reservation(jsonb_build_object('source_id',ng_id('src'),'branch_id',%L,'category_id',%L,'room_id',%L,'check_in',(current_date+500)::text,'check_out',(current_date+502)::text,'guest_phone','0571230001','guest_name','سالب سالب','nightly_rate_halalas',-20000))$q$, ng_id('branch'), ng_id('cat'), ng_id('room')));
-- account opening: negative is a deliberate, reasoned path (4.6 imported negative), listed for completeness
select ng_probe('cash_account.opening (negative allowed by design)', format($q$select fn_admin_set_account_opening(%L::uuid, 1000, current_date, 'probe')$q$, ng_id('cash')),
  format($q$select fn_admin_set_account_opening(%L::uuid, -1000, current_date, 'probe')$q$, ng_id('cash')));
reset role;
-- a field that is allowed to be negative (the imported opening balance, plan 4.6) must still accept it: GAP is the expected verdict there
select case when (name like '%negative allowed by design%' and verdict = 'GAP') or (name not like '%negative allowed by design%' and verdict = 'OK') then 'PASS' else 'FAIL' end as result, name, detail from neg_res order by verdict desc, name;
rollback;
