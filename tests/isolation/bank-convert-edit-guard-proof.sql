-- 0160 proof (LOCAL, rolled back, synthetic isolation DB only): fn_bank_convert needs the edit action. Run on a DB with all migrations incl. 0160 and the isolation fixtures.
-- Phase C (role accounts holding the capability) added per main 01:26. Phase L: legacy and owner accounts. Phase I: one individual-mode account with different grants. Each case converts its own synthetic pending movement.
-- Expected: legacy/owner answers identical before and after 0160 (run the same script with the old definition for the comparison, see -v old=1); individual add-only refused 42501; individual edit allowed; foreign branch/organization refused.
\set ON_ERROR_STOP on
begin;
create temp table res(phase text, who text, mv text, outcome text, moved boolean);
grant all on res to public;
create temp table mv(label text primary key, id uuid, branch uuid);
grant all on mv to public;
create temp table cat0 as select id from expense_categories where organization_id='a1000000-0000-0000-0000-000000000001' and is_active order by id limit 1;
grant select on cat0 to public;

insert into bank_movements(id, organization_id, branch_id, cash_account_id, message_id, kind, direction, amount_halalas, occurred_at, dedupe_key, status)
 select gen_random_uuid(), b.organization_id, b.branch_id, (select id from cash_accounts where branch_id = b.branch_id and kind='cash_box' limit 1), b.message_id, b.kind, 'in', 100, now(), 'BCG-L-owner-own', 'pending'
   from bank_movements b where b.branch_id = 'a2000000-0000-0000-0000-000000000001' limit 1;
insert into mv select 'L-owner-own', id, branch_id from bank_movements where dedupe_key = 'BCG-L-owner-own';

insert into bank_movements(id, organization_id, branch_id, cash_account_id, message_id, kind, direction, amount_halalas, occurred_at, dedupe_key, status)
 select gen_random_uuid(), b.organization_id, b.branch_id, (select id from cash_accounts where branch_id = b.branch_id and kind='cash_box' limit 1), b.message_id, b.kind, 'in', 100, now(), 'BCG-L-manager-b1-own', 'pending'
   from bank_movements b where b.branch_id = 'a2000000-0000-0000-0000-000000000001' limit 1;
insert into mv select 'L-manager-b1-own', id, branch_id from bank_movements where dedupe_key = 'BCG-L-manager-b1-own';

insert into bank_movements(id, organization_id, branch_id, cash_account_id, message_id, kind, direction, amount_halalas, occurred_at, dedupe_key, status)
 select gen_random_uuid(), b.organization_id, b.branch_id, (select id from cash_accounts where branch_id = b.branch_id and kind='cash_box' limit 1), b.message_id, b.kind, 'in', 100, now(), 'BCG-L-supervisor-b1-own', 'pending'
   from bank_movements b where b.branch_id = 'a2000000-0000-0000-0000-000000000001' limit 1;
insert into mv select 'L-supervisor-b1-own', id, branch_id from bank_movements where dedupe_key = 'BCG-L-supervisor-b1-own';

insert into bank_movements(id, organization_id, branch_id, cash_account_id, message_id, kind, direction, amount_halalas, occurred_at, dedupe_key, status)
 select gen_random_uuid(), b.organization_id, b.branch_id, (select id from cash_accounts where branch_id = b.branch_id and kind='cash_box' limit 1), b.message_id, b.kind, 'in', 100, now(), 'BCG-L-finance-b1-own', 'pending'
   from bank_movements b where b.branch_id = 'a2000000-0000-0000-0000-000000000001' limit 1;
insert into mv select 'L-finance-b1-own', id, branch_id from bank_movements where dedupe_key = 'BCG-L-finance-b1-own';

insert into bank_movements(id, organization_id, branch_id, cash_account_id, message_id, kind, direction, amount_halalas, occurred_at, dedupe_key, status)
 select gen_random_uuid(), b.organization_id, b.branch_id, (select id from cash_accounts where branch_id = b.branch_id and kind='cash_box' limit 1), b.message_id, b.kind, 'in', 100, now(), 'BCG-L-manager-b1-otherbranch', 'pending'
   from bank_movements b where b.branch_id = 'a2000000-0000-0000-0000-000000000002' limit 1;
insert into mv select 'L-manager-b1-otherbranch', id, branch_id from bank_movements where dedupe_key = 'BCG-L-manager-b1-otherbranch';

insert into bank_movements(id, organization_id, branch_id, cash_account_id, message_id, kind, direction, amount_halalas, occurred_at, dedupe_key, status)
 select gen_random_uuid(), b.organization_id, b.branch_id, (select id from cash_accounts where branch_id = b.branch_id and kind='cash_box' limit 1), b.message_id, b.kind, 'in', 100, now(), 'BCG-L-manager-hotelb-foreign-org', 'pending'
   from bank_movements b where b.branch_id = 'a2000000-0000-0000-0000-000000000001' limit 1;
insert into mv select 'L-manager-hotelb-foreign-org', id, branch_id from bank_movements where dedupe_key = 'BCG-L-manager-hotelb-foreign-org';

insert into bank_movements(id, organization_id, branch_id, cash_account_id, message_id, kind, direction, amount_halalas, occurred_at, dedupe_key, status)
 select gen_random_uuid(), b.organization_id, b.branch_id, (select id from cash_accounts where branch_id = b.branch_id and kind='cash_box' limit 1), b.message_id, b.kind, 'in', 100, now(), 'BCG-I-addonly', 'pending'
   from bank_movements b where b.branch_id = 'a2000000-0000-0000-0000-000000000001' limit 1;
insert into mv select 'I-addonly', id, branch_id from bank_movements where dedupe_key = 'BCG-I-addonly';

insert into bank_movements(id, organization_id, branch_id, cash_account_id, message_id, kind, direction, amount_halalas, occurred_at, dedupe_key, status)
 select gen_random_uuid(), b.organization_id, b.branch_id, (select id from cash_accounts where branch_id = b.branch_id and kind='cash_box' limit 1), b.message_id, b.kind, 'in', 100, now(), 'BCG-I-edit', 'pending'
   from bank_movements b where b.branch_id = 'a2000000-0000-0000-0000-000000000001' limit 1;
insert into mv select 'I-edit', id, branch_id from bank_movements where dedupe_key = 'BCG-I-edit';

insert into bank_movements(id, organization_id, branch_id, cash_account_id, message_id, kind, direction, amount_halalas, occurred_at, dedupe_key, status)
 select gen_random_uuid(), b.organization_id, b.branch_id, (select id from cash_accounts where branch_id = b.branch_id and kind='cash_box' limit 1), b.message_id, b.kind, 'in', 100, now(), 'BCG-I-edit-nosens', 'pending'
   from bank_movements b where b.branch_id = 'a2000000-0000-0000-0000-000000000001' limit 1;
insert into mv select 'I-edit-nosens', id, branch_id from bank_movements where dedupe_key = 'BCG-I-edit-nosens';

insert into bank_movements(id, organization_id, branch_id, cash_account_id, message_id, kind, direction, amount_halalas, occurred_at, dedupe_key, status)
 select gen_random_uuid(), b.organization_id, b.branch_id, (select id from cash_accounts where branch_id = b.branch_id and kind='cash_box' limit 1), b.message_id, b.kind, 'in', 100, now(), 'BCG-I-edit-otherbranch', 'pending'
   from bank_movements b where b.branch_id = 'a2000000-0000-0000-0000-000000000002' limit 1;
insert into mv select 'I-edit-otherbranch', id, branch_id from bank_movements where dedupe_key = 'BCG-I-edit-otherbranch';

insert into bank_movements(id, organization_id, branch_id, cash_account_id, message_id, kind, direction, amount_halalas, occurred_at, dedupe_key, status)
 select gen_random_uuid(), b.organization_id, b.branch_id, (select id from cash_accounts where branch_id = b.branch_id and kind='cash_box' limit 1), b.message_id, b.kind, 'in', 100, now(), 'BCG-I-viewonly', 'pending'
   from bank_movements b where b.branch_id = 'a2000000-0000-0000-0000-000000000001' limit 1;
insert into mv select 'I-viewonly', id, branch_id from bank_movements where dedupe_key = 'BCG-I-viewonly';

insert into bank_movements(id, organization_id, branch_id, cash_account_id, message_id, kind, direction, amount_halalas, occurred_at, dedupe_key, status)
 select gen_random_uuid(), b.organization_id, b.branch_id, (select id from cash_accounts where branch_id = b.branch_id and kind='cash_box' limit 1), b.message_id, b.kind, 'in', 100, now(), 'BCG-L-owner-hotelb', 'pending' from bank_movements b where b.branch_id = 'a2000000-0000-0000-0000-000000000001' limit 1;
insert into mv select 'L-owner-hotelb-foreign-org', id, branch_id from bank_movements where dedupe_key = 'BCG-L-owner-hotelb';
select iso.set_claims('a4000000-0000-0000-0000-0000000000b1');
set local role authenticated;
do $$ declare r text; begin begin perform fn_bank_convert((select id from mv where label='L-owner-hotelb-foreign-org'), jsonb_build_object('description','bcg proof','category_id',(select id from cat0))); r:='ACCEPTED'; exception when others then r:=sqlstate||' '||sqlerrm; end; insert into res values ('L','owner-hotelb','L-owner-hotelb-foreign-org', r, null); end $$;
reset role;
select iso.set_claims('a4000000-0000-0000-0000-0000000000a1');
set local role authenticated;
do $$ declare r text; m uuid := (select id from mv where label='L-owner-own'); st text; begin
  begin perform fn_bank_convert(m, jsonb_build_object('description','bcg proof','category_id',(select id from cat0))); r:='ACCEPTED'; exception when others then r:=sqlstate||' '||sqlerrm; end;
  insert into res values ('L','owner','L-owner-own', r, null);
end $$;
reset role;
update res set moved = (select status='converted' from bank_movements where id=(select id from mv where label='L-owner-own')) where mv='L-owner-own';
select iso.set_claims('a4000000-0000-0000-0000-0000000000a2');
set local role authenticated;
do $$ declare r text; m uuid := (select id from mv where label='L-manager-b1-own'); st text; begin
  begin perform fn_bank_convert(m, jsonb_build_object('description','bcg proof','category_id',(select id from cat0))); r:='ACCEPTED'; exception when others then r:=sqlstate||' '||sqlerrm; end;
  insert into res values ('L','manager-b1','L-manager-b1-own', r, null);
end $$;
reset role;
update res set moved = (select status='converted' from bank_movements where id=(select id from mv where label='L-manager-b1-own')) where mv='L-manager-b1-own';
select iso.set_claims('a4000000-0000-0000-0000-0000000000a4');
set local role authenticated;
do $$ declare r text; m uuid := (select id from mv where label='L-supervisor-b1-own'); st text; begin
  begin perform fn_bank_convert(m, jsonb_build_object('description','bcg proof','category_id',(select id from cat0))); r:='ACCEPTED'; exception when others then r:=sqlstate||' '||sqlerrm; end;
  insert into res values ('L','supervisor-b1','L-supervisor-b1-own', r, null);
end $$;
reset role;
update res set moved = (select status='converted' from bank_movements where id=(select id from mv where label='L-supervisor-b1-own')) where mv='L-supervisor-b1-own';
select iso.set_claims('a4000000-0000-0000-0000-0000000000a6');
set local role authenticated;
do $$ declare r text; m uuid := (select id from mv where label='L-finance-b1-own'); st text; begin
  begin perform fn_bank_convert(m, jsonb_build_object('description','bcg proof','category_id',(select id from cat0))); r:='ACCEPTED'; exception when others then r:=sqlstate||' '||sqlerrm; end;
  insert into res values ('L','finance-b1','L-finance-b1-own', r, null);
end $$;
reset role;
update res set moved = (select status='converted' from bank_movements where id=(select id from mv where label='L-finance-b1-own')) where mv='L-finance-b1-own';
select iso.set_claims('a4000000-0000-0000-0000-0000000000a2');
set local role authenticated;
do $$ declare r text; m uuid := (select id from mv where label='L-manager-b1-otherbranch'); st text; begin
  begin perform fn_bank_convert(m, jsonb_build_object('description','bcg proof','category_id',(select id from cat0))); r:='ACCEPTED'; exception when others then r:=sqlstate||' '||sqlerrm; end;
  insert into res values ('L','manager-b1','L-manager-b1-otherbranch', r, null);
end $$;
reset role;
update res set moved = (select status='converted' from bank_movements where id=(select id from mv where label='L-manager-b1-otherbranch')) where mv='L-manager-b1-otherbranch';
select iso.set_claims('a4000000-0000-0000-0000-0000000000b2');
set local role authenticated;
do $$ declare r text; m uuid := (select id from mv where label='L-manager-hotelb-foreign-org'); st text; begin
  begin perform fn_bank_convert(m, jsonb_build_object('description','bcg proof','category_id',(select id from cat0))); r:='ACCEPTED'; exception when others then r:=sqlstate||' '||sqlerrm; end;
  insert into res values ('L','manager-hotelb','L-manager-hotelb-foreign-org', r, null);
end $$;
reset role;
update res set moved = (select status='converted' from bank_movements where id=(select id from mv where label='L-manager-hotelb-foreign-org')) where mv='L-manager-hotelb-foreign-org';
-- Phase C: legacy ROLE accounts that HOLD the capability (role_permissions grants bank.manage to manager/finance in both organisations; rolled back)
insert into role_permissions(organization_id, capability, role, allowed) values
 ('a1000000-0000-0000-0000-000000000001','bank.manage','manager',true),('a1000000-0000-0000-0000-000000000001','bank.manage','finance',true),('a1000000-0000-0000-0000-000000000002','bank.manage','manager',true)
 on conflict (organization_id, capability, role) do update set allowed = true;
insert into bank_movements(id, organization_id, branch_id, cash_account_id, message_id, kind, direction, amount_halalas, occurred_at, dedupe_key, status)
 select gen_random_uuid(), b.organization_id, b.branch_id, (select id from cash_accounts where branch_id = b.branch_id and kind='cash_box' limit 1), b.message_id, b.kind, 'in', 100, now(), 'BCG-C-manager-b1-own', 'pending' from bank_movements b where b.branch_id = 'a2000000-0000-0000-0000-000000000001' limit 1;
insert into mv select 'C-manager-b1-own', id, branch_id from bank_movements where dedupe_key = 'BCG-C-manager-b1-own';
select iso.set_claims('a4000000-0000-0000-0000-0000000000a2');
set local role authenticated;
do $$ declare r text; begin begin perform fn_bank_convert((select id from mv where label='C-manager-b1-own'), jsonb_build_object('description','bcg proof','category_id',(select id from cat0))); r:='ACCEPTED'; exception when others then r:=sqlstate||' '||sqlerrm; end; insert into res values ('C','manager-b1-holder','C-manager-b1-own', r, null); end $$;
reset role;
update res set moved = (select status='converted' from bank_movements where id=(select id from mv where label='C-manager-b1-own')) where mv='C-manager-b1-own';
insert into bank_movements(id, organization_id, branch_id, cash_account_id, message_id, kind, direction, amount_halalas, occurred_at, dedupe_key, status)
 select gen_random_uuid(), b.organization_id, b.branch_id, (select id from cash_accounts where branch_id = b.branch_id and kind='cash_box' limit 1), b.message_id, b.kind, 'in', 100, now(), 'BCG-C-finance-b1-own', 'pending' from bank_movements b where b.branch_id = 'a2000000-0000-0000-0000-000000000001' limit 1;
insert into mv select 'C-finance-b1-own', id, branch_id from bank_movements where dedupe_key = 'BCG-C-finance-b1-own';
select iso.set_claims('a4000000-0000-0000-0000-0000000000a6');
set local role authenticated;
do $$ declare r text; begin begin perform fn_bank_convert((select id from mv where label='C-finance-b1-own'), jsonb_build_object('description','bcg proof','category_id',(select id from cat0))); r:='ACCEPTED'; exception when others then r:=sqlstate||' '||sqlerrm; end; insert into res values ('C','finance-b1-holder','C-finance-b1-own', r, null); end $$;
reset role;
update res set moved = (select status='converted' from bank_movements where id=(select id from mv where label='C-finance-b1-own')) where mv='C-finance-b1-own';
insert into bank_movements(id, organization_id, branch_id, cash_account_id, message_id, kind, direction, amount_halalas, occurred_at, dedupe_key, status)
 select gen_random_uuid(), b.organization_id, b.branch_id, (select id from cash_accounts where branch_id = b.branch_id and kind='cash_box' limit 1), b.message_id, b.kind, 'in', 100, now(), 'BCG-C-manager-b1-otherbranch', 'pending' from bank_movements b where b.branch_id = 'a2000000-0000-0000-0000-000000000002' limit 1;
insert into mv select 'C-manager-b1-otherbranch', id, branch_id from bank_movements where dedupe_key = 'BCG-C-manager-b1-otherbranch';
select iso.set_claims('a4000000-0000-0000-0000-0000000000a2');
set local role authenticated;
do $$ declare r text; begin begin perform fn_bank_convert((select id from mv where label='C-manager-b1-otherbranch'), jsonb_build_object('description','bcg proof','category_id',(select id from cat0))); r:='ACCEPTED'; exception when others then r:=sqlstate||' '||sqlerrm; end; insert into res values ('C','manager-b1-holder-otherbranch','C-manager-b1-otherbranch', r, null); end $$;
reset role;
update res set moved = (select status='converted' from bank_movements where id=(select id from mv where label='C-manager-b1-otherbranch')) where mv='C-manager-b1-otherbranch';
insert into bank_movements(id, organization_id, branch_id, cash_account_id, message_id, kind, direction, amount_halalas, occurred_at, dedupe_key, status)
 select gen_random_uuid(), b.organization_id, b.branch_id, (select id from cash_accounts where branch_id = b.branch_id and kind='cash_box' limit 1), b.message_id, b.kind, 'in', 100, now(), 'BCG-C-manager-hotelb-foreign', 'pending' from bank_movements b where b.branch_id = 'a2000000-0000-0000-0000-000000000001' limit 1;
insert into mv select 'C-manager-hotelb-foreign', id, branch_id from bank_movements where dedupe_key = 'BCG-C-manager-hotelb-foreign';
select iso.set_claims('a4000000-0000-0000-0000-0000000000b2');
set local role authenticated;
do $$ declare r text; begin begin perform fn_bank_convert((select id from mv where label='C-manager-hotelb-foreign'), jsonb_build_object('description','bcg proof','category_id',(select id from cat0))); r:='ACCEPTED'; exception when others then r:=sqlstate||' '||sqlerrm; end; insert into res values ('C','manager-hotelb-holder-foreign-org','C-manager-hotelb-foreign', r, null); end $$;
reset role;
update res set moved = (select status='converted' from bank_movements where id=(select id from mv where label='C-manager-hotelb-foreign')) where mv='C-manager-hotelb-foreign';
delete from staff_page_access where staff_id=(select id from staff_profiles where auth_user_id='a4000000-0000-0000-0000-0000000000a4');
insert into staff_page_access(staff_id, organization_id, enabled, page_grants, sensitive_grants)
 select s.id, s.organization_id, true, jsonb_build_object('/admin/bank-mail', jsonb_build_object('view','true','add','true','edit','false','delete','false')), '["bank.manage"]'::jsonb
   from staff_profiles s where s.auth_user_id='a4000000-0000-0000-0000-0000000000a4';

select iso.set_claims('a4000000-0000-0000-0000-0000000000a4');
set local role authenticated;
do $$ declare r text; m uuid := (select id from mv where label='I-addonly'); st text; begin
  begin perform fn_bank_convert(m, jsonb_build_object('description','bcg proof','category_id',(select id from cat0))); r:='ACCEPTED'; exception when others then r:=sqlstate||' '||sqlerrm; end;
  insert into res values ('I','ind-add-only','I-addonly', r, null);
end $$;
reset role;
update res set moved = (select status='converted' from bank_movements where id=(select id from mv where label='I-addonly')) where mv='I-addonly';
delete from staff_page_access where staff_id=(select id from staff_profiles where auth_user_id='a4000000-0000-0000-0000-0000000000a4');
insert into staff_page_access(staff_id, organization_id, enabled, page_grants, sensitive_grants)
 select s.id, s.organization_id, true, jsonb_build_object('/admin/bank-mail', jsonb_build_object('view','true','add','true','edit','true','delete','false')), '["bank.manage"]'::jsonb
   from staff_profiles s where s.auth_user_id='a4000000-0000-0000-0000-0000000000a4';

select iso.set_claims('a4000000-0000-0000-0000-0000000000a4');
set local role authenticated;
do $$ declare r text; m uuid := (select id from mv where label='I-edit'); st text; begin
  begin perform fn_bank_convert(m, jsonb_build_object('description','bcg proof','category_id',(select id from cat0))); r:='ACCEPTED'; exception when others then r:=sqlstate||' '||sqlerrm; end;
  insert into res values ('I','ind-edit','I-edit', r, null);
end $$;
reset role;
update res set moved = (select status='converted' from bank_movements where id=(select id from mv where label='I-edit')) where mv='I-edit';
select iso.set_claims('a4000000-0000-0000-0000-0000000000a4');
set local role authenticated;
do $$ declare r text; m uuid := (select id from mv where label='I-edit-otherbranch'); st text; begin
  begin perform fn_bank_convert(m, jsonb_build_object('description','bcg proof','category_id',(select id from cat0))); r:='ACCEPTED'; exception when others then r:=sqlstate||' '||sqlerrm; end;
  insert into res values ('I','ind-edit-otherbranch','I-edit-otherbranch', r, null);
end $$;
reset role;
update res set moved = (select status='converted' from bank_movements where id=(select id from mv where label='I-edit-otherbranch')) where mv='I-edit-otherbranch';
delete from staff_page_access where staff_id=(select id from staff_profiles where auth_user_id='a4000000-0000-0000-0000-0000000000a4');
insert into staff_page_access(staff_id, organization_id, enabled, page_grants, sensitive_grants)
 select s.id, s.organization_id, true, jsonb_build_object('/admin/bank-mail', jsonb_build_object('view','true','add','true','edit','true','delete','false')), '[]'::jsonb
   from staff_profiles s where s.auth_user_id='a4000000-0000-0000-0000-0000000000a4';

select iso.set_claims('a4000000-0000-0000-0000-0000000000a4');
set local role authenticated;
do $$ declare r text; m uuid := (select id from mv where label='I-edit-nosens'); st text; begin
  begin perform fn_bank_convert(m, jsonb_build_object('description','bcg proof','category_id',(select id from cat0))); r:='ACCEPTED'; exception when others then r:=sqlstate||' '||sqlerrm; end;
  insert into res values ('I','ind-edit-no-sensitive','I-edit-nosens', r, null);
end $$;
reset role;
update res set moved = (select status='converted' from bank_movements where id=(select id from mv where label='I-edit-nosens')) where mv='I-edit-nosens';
delete from staff_page_access where staff_id=(select id from staff_profiles where auth_user_id='a4000000-0000-0000-0000-0000000000a4');
insert into staff_page_access(staff_id, organization_id, enabled, page_grants, sensitive_grants)
 select s.id, s.organization_id, true, jsonb_build_object('/admin/bank-mail', jsonb_build_object('view','false','add','true','edit','true','delete','false')), '["bank.manage"]'::jsonb
   from staff_profiles s where s.auth_user_id='a4000000-0000-0000-0000-0000000000a4';

select iso.set_claims('a4000000-0000-0000-0000-0000000000a4');
set local role authenticated;
do $$ declare r text; m uuid := (select id from mv where label='I-viewonly'); st text; begin
  begin perform fn_bank_convert(m, jsonb_build_object('description','bcg proof','category_id',(select id from cat0))); r:='ACCEPTED'; exception when others then r:=sqlstate||' '||sqlerrm; end;
  insert into res values ('I','ind-edit-view-only','I-viewonly', r, null);
end $$;
reset role;
update res set moved = (select status='converted' from bank_movements where id=(select id from mv where label='I-viewonly')) where mv='I-viewonly';
select phase, who, mv, outcome, moved from res order by phase desc, mv;
rollback;
