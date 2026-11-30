-- 0166 tests (written fresh 30 Nov 2026 against the real interfaces): correcting an issued invoice by a linked credit note
\set ON_ERROR_STOP on
begin;
create temp table res(name text primary key, ok boolean not null, detail text);
grant all on res to public;
create temp table ids(k text primary key, v uuid);
grant all on ids to public;
insert into organizations(id, name_ar) values ('00000000-0000-0000-0000-000000000002','منشأة أخرى') on conflict do nothing;
insert into branches(id, organization_id, name_ar) values ('00000000-0000-0000-0000-000000000011','00000000-0000-0000-0000-000000000002','فرع آخر') on conflict do nothing;
insert into staff_profiles(id, auth_user_id, organization_id, full_name, email, role) values
 ('10000000-0000-0000-0000-000000000001','a0000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001','المالك','owner@test.local','owner'),
 ('10000000-0000-0000-0000-000000000005','a0000000-0000-0000-0000-000000000005','00000000-0000-0000-0000-000000000002','مالك آخر','owner2@test.local','owner')
on conflict (id) do nothing;
insert into staff_profiles(id,auth_user_id,organization_id,full_name,email,role) values
 ('f1660000-0000-4000-8000-000000000002','f1660000-0000-4000-9000-000000000002','00000000-0000-0000-0000-000000000001','Legacy manager','c-mgr@example.test','manager'),
 ('f1660000-0000-4000-8000-000000000003','f1660000-0000-4000-9000-000000000003','00000000-0000-0000-0000-000000000001','Ind manager add only','c-add@example.test','manager'),
 ('f1660000-0000-4000-8000-000000000004','f1660000-0000-4000-9000-000000000004','00000000-0000-0000-0000-000000000001','Supervisor','c-sup@example.test','supervisor'),
 ('f1660000-0000-4000-8000-000000000005','f1660000-0000-4000-9000-000000000005','00000000-0000-0000-0000-000000000001','Finance','c-fin@example.test','finance'),
 ('f1660000-0000-4000-8000-000000000006','f1660000-0000-4000-9000-000000000006','00000000-0000-0000-0000-000000000001','Housekeeping','c-hk@example.test','housekeeping'),
 ('f1660000-0000-4000-8000-000000000007','f1660000-0000-4000-9000-000000000007','00000000-0000-0000-0000-000000000001','Ind manager delete','c-del@example.test','manager');
insert into branch_memberships(staff_id, branch_id) select id, '00000000-0000-0000-0000-000000000010' from staff_profiles where email like 'c-%@example.test' on conflict do nothing;
insert into staff_page_access(staff_id,organization_id,enabled,page_grants,sensitive_grants) values
 ('f1660000-0000-4000-8000-000000000003','00000000-0000-0000-0000-000000000001',true,'{"/staff/payments":{"view":true,"add":true}}','[]'),
 ('f1660000-0000-4000-8000-000000000007','00000000-0000-0000-0000-000000000001',true,'{"/staff/payments":{"view":true,"delete":true}}','[]');
insert into staff_profiles(id,auth_user_id,organization_id,full_name,email,role) values
 ('f1660000-0000-4000-8000-000000000008','f1660000-0000-4000-9000-000000000008','00000000-0000-0000-0000-000000000001','Ind manager cap and delete','x-full@example.test','manager'),
 ('f1660000-0000-4000-8000-000000000009','f1660000-0000-4000-9000-000000000009','00000000-0000-0000-0000-000000000001','Manager without the branch','x-nobranch@example.test','manager');
insert into branch_memberships(staff_id, branch_id) values ('f1660000-0000-4000-8000-000000000008','00000000-0000-0000-0000-000000000010') on conflict do nothing;
insert into staff_page_access(staff_id,organization_id,enabled,page_grants,sensitive_grants) values
 ('f1660000-0000-4000-8000-000000000008','00000000-0000-0000-0000-000000000001',true,'{"/staff/payments":{"view":true,"edit":true,"delete":true}}','["invoice.edit"]');
insert into staff_profiles(id,auth_user_id,organization_id,full_name,email,role) values
 ('f1660000-0000-4000-8000-00000000000a','f1660000-0000-4000-9000-00000000000a','00000000-0000-0000-0000-000000000001','Ind supervisor delete','x-sup@example.test','supervisor');
insert into branch_memberships(staff_id, branch_id) values ('f1660000-0000-4000-8000-00000000000a','00000000-0000-0000-0000-000000000010') on conflict do nothing;
insert into staff_page_access(staff_id,organization_id,enabled,page_grants,sensitive_grants) values
 ('f1660000-0000-4000-8000-00000000000a','00000000-0000-0000-0000-000000000001',true,'{"/staff/payments":{"view":true,"delete":true}}','[]');
insert into staff_profiles(id,auth_user_id,organization_id,full_name,email,role,is_active) values
 ('f1660000-0000-4000-8000-00000000000b','f1660000-0000-4000-9000-00000000000b','00000000-0000-0000-0000-000000000001','Disabled row supervisor','x-dis@example.test','supervisor',true),
 ('f1660000-0000-4000-8000-00000000000c','f1660000-0000-4000-9000-00000000000c','00000000-0000-0000-0000-000000000001','Inactive manager','x-off@example.test','manager',false);
insert into branch_memberships(staff_id, branch_id) values ('f1660000-0000-4000-8000-00000000000b','00000000-0000-0000-0000-000000000010'),('f1660000-0000-4000-8000-00000000000c','00000000-0000-0000-0000-000000000010') on conflict do nothing;
insert into staff_page_access(staff_id,organization_id,enabled,page_grants,sensitive_grants) values
 ('f1660000-0000-4000-8000-00000000000b','00000000-0000-0000-0000-000000000001',false,'{"/staff/payments":{"view":true,"delete":true}}','[]'),
 ('f1660000-0000-4000-8000-00000000000c','00000000-0000-0000-0000-000000000001',true,'{"/staff/payments":{"view":true,"delete":true}}','[]');
insert into staff_profiles(id,auth_user_id,organization_id,full_name,email,role) values
 ('f1660000-0000-4000-8000-00000000000d','f1660000-0000-4000-9000-00000000000d','00000000-0000-0000-0000-000000000001','Ind manager delete no view','x-nv@example.test','manager'),
 ('f1660000-0000-4000-8000-00000000000e','f1660000-0000-4000-9000-00000000000e','00000000-0000-0000-0000-000000000001','Ind manager view only','x-vo@example.test','manager'),
 ('f1660000-0000-4000-8000-00000000000f','f1660000-0000-4000-9000-00000000000f','00000000-0000-0000-0000-000000000002','Other hotel ind manager','x-oh@example.test','manager');
insert into branch_memberships(staff_id, branch_id) values ('f1660000-0000-4000-8000-00000000000d','00000000-0000-0000-0000-000000000010'),('f1660000-0000-4000-8000-00000000000e','00000000-0000-0000-0000-000000000010'),('f1660000-0000-4000-8000-00000000000f','00000000-0000-0000-0000-000000000011') on conflict do nothing;
insert into staff_page_access(staff_id,organization_id,enabled,page_grants,sensitive_grants) values
 ('f1660000-0000-4000-8000-00000000000d','00000000-0000-0000-0000-000000000001',true,'{"/staff/payments":{"delete":true}}','[]'),
 ('f1660000-0000-4000-8000-00000000000e','00000000-0000-0000-0000-000000000001',true,'{"/staff/payments":{"view":true}}','[]'),
 ('f1660000-0000-4000-8000-00000000000f','00000000-0000-0000-0000-000000000002',true,'{"/staff/payments":{"view":true,"delete":true}}','[]');
create function pg_temp.login(uid text) returns void language sql as $$select set_config('request.jwt.claim.sub',uid,false)::text::void$$;
create function pg_temp.t_id(k text) returns uuid language sql security definer as $$ select v from ids where k=$1 $$;
create function pg_temp.today() returns date language sql security definer as $$ select fn_branch_today('00000000-0000-0000-0000-000000000010') $$;
grant execute on function pg_temp.today() to public;
select pg_temp.login('a0000000-0000-0000-0000-000000000001');
set role authenticated;
do $$ declare r jsonb; inv jsonb; d date := pg_temp.today(); i int; begin
  r := fn_admin_upsert_room_category(jsonb_build_object('branch_id','00000000-0000-0000-0000-000000000010','name_ar','نوع تصحيح','base_capacity',2,'max_capacity',3,'base_price_halalas',10000));
  insert into ids values ('cat',(r->>'id')::uuid);
  r := fn_admin_upsert_room(jsonb_build_object('branch_id','00000000-0000-0000-0000-000000000010','category_id',pg_temp.t_id('cat'),'room_number','CR-1'));
  insert into ids values ('u1',(r->>'id')::uuid);
  for i in 1..16 loop
    r := fn_staff_create_reservation(jsonb_build_object('branch_id','00000000-0000-0000-0000-000000000010','category_id',pg_temp.t_id('cat'),'room_id',pg_temp.t_id('u1'),'check_in',d+600+i*10,'check_out',d+603+i*10,'guest_name','ضيف تصحيح '||(array['اول','ثاني','ثالث','رابع','خامس','سادس','سابع','ثامن','تاسع','عاشر','حادي','ثاني عشر','ثالث عشر','رابع عشر','خامس عشر','سادس عشر'])[i],'guest_phone','05000772'||lpad(i::text,2,'0'),'source_id','00000000-0000-0000-0000-000000000021'));
    insert into ids values ('r'||i,(r->>'id')::uuid);
    inv := fn_staff_issue_invoice(jsonb_build_object('reservation_id',(r->>'id')::uuid));
    insert into ids values ('inv'||i,(inv->>'id')::uuid);
  end loop;
end $$;
reset role;
create function pg_temp.snap(inv uuid) returns text language sql security definer as $$ select md5(to_jsonb(i)::text) from invoices i where id=$1 $$;
create function pg_temp.docs(rv uuid) returns text language sql security definer as $$
  select (select count(*) from invoices where reservation_id=$1 and doc_kind='invoice')||'/'||(select count(*) from invoices where reservation_id=$1 and doc_kind='credit_note') $$;
create function pg_temp.corr(uid text, p jsonb, out st text, out msg text, out j jsonb) language plpgsql as $$
begin
  perform pg_temp.login(uid);
  begin j := fn_staff_correct_invoice(p); st:='ok'; msg:='';
  exception when others then st:=sqlstate; msg:=sqlerrm; j:=null; end;
end $$;
create temp table kv(k text primary key, v text); grant all on kv to public;
insert into kv values ('snap1', pg_temp.snap(pg_temp.t_id('inv1'))), ('docs1', pg_temp.docs(pg_temp.t_id('r1'))), ('unin1', (select fn_uninvoiced_value(pg_temp.t_id('r1'))::text));
-- the paid-nothing fixture: no payment recorded anywhere, the correction must not need one
set role authenticated;
-- T1 empty reason: refused, nothing written
insert into res select 'T1 empty reason refused, no documents written', st='P0001' and msg like 'VALIDATION: reason%' and pg_temp.docs(pg_temp.t_id('r1'))=(select v from kv where k='docs1'), st||' '||msg
  from pg_temp.corr('a0000000-0000-0000-0000-000000000001', jsonb_build_object('invoice_id', pg_temp.t_id('inv1'), 'reason', '  ', 'bill_to', jsonb_build_object('name','x')));
-- T2 other hotel owner: refused, nothing written
insert into res select 'T2 other-hotel owner refused, no documents written', st='42501' and pg_temp.docs(pg_temp.t_id('r1'))=(select v from kv where k='docs1'), st||' '||msg
  from pg_temp.corr('a0000000-0000-0000-0000-000000000005', jsonb_build_object('invoice_id', pg_temp.t_id('inv1'), 'reason', 'x', 'bill_to', jsonb_build_object('name','x')));
-- T3 unchanged correction is a no-op
insert into res select 'T3 unchanged correction returns unchanged, no documents', st='ok' and (j->>'unchanged')::boolean and pg_temp.docs(pg_temp.t_id('r1'))=(select v from kv where k='docs1'), st||' '||coalesce(j::text,msg)
  from pg_temp.corr('a0000000-0000-0000-0000-000000000001', jsonb_build_object('invoice_id', pg_temp.t_id('inv1'), 'reason', 'no change'));
-- T4 the in-place edit of an issued invoice is refused
do $$ declare m1 text; begin
  perform pg_temp.login('a0000000-0000-0000-0000-000000000001');
  begin perform fn_staff_edit_invoice(jsonb_build_object('invoice_id', pg_temp.t_id('inv1'), 'reason', 'x', 'bill_to', jsonb_build_object('name','y'))); m1 := 'no error'; exception when others then m1 := sqlerrm; end;
  insert into kv values ('edit_msg', m1);
end $$;
insert into res select 'T4 in-place edit of an issued invoice refused with ISSUED_USE_CORRECTION, original unchanged',
  (select v from kv where k='edit_msg') like 'ISSUED_USE_CORRECTION%' and pg_temp.snap(pg_temp.t_id('inv1'))=(select v from kv where k='snap1'), (select v from kv where k='edit_msg');
reset role;
update invoices set e_invoice_ref='ORIGINAL-EINV-REF' where id=pg_temp.t_id('inv1');
update kv set v=pg_temp.snap(pg_temp.t_id('inv1')) where k='snap1';
set role authenticated;
-- T5 POSITIVE correction of the bill-to name, no payment method given
create temp table pos as select * from pg_temp.corr('a0000000-0000-0000-0000-000000000001', jsonb_build_object('invoice_id', pg_temp.t_id('inv1'), 'reason', 'اسم العميل خطأ', 'bill_to', jsonb_build_object('name','اسم صحيح')));
grant all on pos to public;
reset role;
insert into res select 'T5 correction ok: credit note and replacement created, one of each', (select st from pos)='ok' and pg_temp.docs(pg_temp.t_id('r1'))='2/1', (select st||' '||msg||' '||coalesce(j::text,'') from pos);
insert into res select 'T6 original row byte-identical after the correction', pg_temp.snap(pg_temp.t_id('inv1'))=(select v from kv where k='snap1'), '';
insert into res select 'T7 credit note: doc_kind, linked to the original, full amounts, own number',
  exists (select 1 from invoices c, invoices o where c.id=((select j from pos)->>'credit_note_id')::uuid and o.id=pg_temp.t_id('inv1') and c.doc_kind='credit_note' and c.credit_note_of=o.id
          and c.total_halalas=o.total_halalas and c.subtotal_halalas=o.subtotal_halalas and c.tax_halalas=o.tax_halalas and c.number<>o.number), '';
insert into res select 'T7b credit note never copies original electronic reference',exists(select 1 from invoices c where c.id=((select j from pos)->>'credit_note_id')::uuid and c.e_invoice_ref is null) and (select e_invoice_ref from invoices where id=pg_temp.t_id('inv1'))='ORIGINAL-EINV-REF','';
insert into res select 'T8 replacement: new number, linked to the original, corrected bill-to, still issued',
  exists (select 1 from invoices x, invoices o where x.id=((select j from pos)->>'id')::uuid and o.id=pg_temp.t_id('inv1') and x.replaces_invoice_id=o.id and x.doc_kind='invoice'
          and x.status='issued' and x.number<>o.number and x.bill_to->>'name'='اسم صحيح' and x.total_halalas=o.total_halalas and x.credit_note_of is null), '';
insert into res select 'T9 the three numbers are distinct and unique per hotel', (select count(distinct number)=3 from invoices where id in (pg_temp.t_id('inv1'), ((select j from pos)->>'credit_note_id')::uuid, ((select j from pos)->>'id')::uuid)), '';
insert into res select 'T10 netting: uninvoiced value unchanged, markers point to the replacement, no charge freed or doubled',
  (select fn_uninvoiced_value(pg_temp.t_id('r1'))::text)=(select v from kv where k='unin1')
  and not exists (select 1 from reservation_charges where reservation_id=pg_temp.t_id('r1') and total_halalas<>0 and invoice_id is distinct from ((select j from pos)->>'id')::uuid), (select fn_uninvoiced_value(pg_temp.t_id('r1'))::text);
insert into res select 'T11 review item and audit entries carry the reason',
  exists (select 1 from review_items where kind='invoice_corrected' and entity_id=((select j from pos)->>'id')::uuid and reason like '%خطأ%')
  and exists (select 1 from audit_events where action='invoice.corrected' and entity_id=((select j from pos)->>'id')::uuid)
  and exists (select 1 from audit_events where action='invoice.credit_note' and entity_id=((select j from pos)->>'credit_note_id')::uuid), '';
set role authenticated;
-- T11b a corrected original is not cancelled as well
do $$ declare m text; begin
  perform pg_temp.login('a0000000-0000-0000-0000-000000000001');
  begin perform fn_cancel_invoice(pg_temp.t_id('inv1'), 'x'); m := 'no error'; exception when others then m := sqlerrm; end;
  insert into kv values ('cancel_corrected', m);
end $$;
insert into res select 'T11b an invoice that already has a credit note is not cancelled as well', (select v from kv where k='cancel_corrected') like 'INVOICE_ALREADY_CORRECTED%', (select v from kv where k='cancel_corrected');
-- T12 the corrected original cannot be corrected again; nothing new written
insert into res select 'T12 second correction of the same original refused (INVOICE_ALREADY_CORRECTED)', msg like 'INVOICE_ALREADY_CORRECTED%' and pg_temp.docs(pg_temp.t_id('r1'))='2/1', st||' '||msg
  from pg_temp.corr('a0000000-0000-0000-0000-000000000001', jsonb_build_object('invoice_id', pg_temp.t_id('inv1'), 'reason', 'again', 'bill_to', jsonb_build_object('name','z')));
-- T13 a credit note is not an invoice to correct
insert into res select 'T13 a credit note cannot be corrected', msg like 'INVOICE_STATUS_INVALID%', st||' '||msg
  from pg_temp.corr('a0000000-0000-0000-0000-000000000001', jsonb_build_object('invoice_id', ((select j from pos)->>'credit_note_id')::uuid, 'reason', 'x', 'bill_to', jsonb_build_object('name','z')));
-- T14 the replacement is itself an issued invoice and can be corrected (chain)
create temp table pos2 as select * from pg_temp.corr('a0000000-0000-0000-0000-000000000001', jsonb_build_object('invoice_id', ((select j from pos)->>'id')::uuid, 'reason', 'تصحيح ثان', 'bill_to', jsonb_build_object('name','اسم ثالث')));
grant all on pos2 to public;
reset role;
insert into res select 'T14 chain: the replacement is corrected again, 3 live-or-linked invoices and 2 credit notes', (select st from pos2)='ok' and pg_temp.docs(pg_temp.t_id('r1'))='3/2', (select st||' '||msg from pos2);
insert into res select 'T15 after the chain exactly one live invoice carries each charge', (select count(*) from invoices i where i.reservation_id=pg_temp.t_id('r1') and i.status='issued' and i.doc_kind='invoice' and not exists (select 1 from invoices c where c.credit_note_of=i.id))=1
  and (select fn_uninvoiced_value(pg_temp.t_id('r1'))::text)=(select v from kv where k='unin1'), '';
-- T16 nothing left to invoice after a correction: no double invoicing
set role authenticated;
insert into res values ('T16 issuing a new invoice after a correction finds nothing left (no double invoicing)', false, 'pending');
do $$ declare m text; begin
  perform pg_temp.login('a0000000-0000-0000-0000-000000000001');
  begin perform fn_staff_issue_invoice(jsonb_build_object('reservation_id', pg_temp.t_id('r1'))); m := 'no error'; exception when others then m := sqlerrm; end;
  insert into kv values ('reissue', m);
end $$;
reset role;
update res set ok = (select v from kv where k='reissue') like 'NOTHING_TO_INVOICE%', detail = (select v from kv where k='reissue') where name like 'T16%';
-- T17 immutability: no write to an issued original, a credit note, or a replacement succeeds (superuser included)
do $$ declare m text[] := '{}'; id1 uuid := pg_temp.t_id('inv2'); cn uuid; begin
  begin update invoices set total_halalas = total_halalas + 1 where id = id1; m := m || 'total'; exception when others then if sqlerrm like 'ISSUED_DOCUMENT_IMMUTABLE%' then null; else m := m || sqlerrm; end if; end;
  begin update invoices set status = 'cancelled' where id = id1; m := m || 'status'; exception when others then if sqlerrm like 'ISSUED_DOCUMENT_IMMUTABLE%' then null; else m := m || sqlerrm; end if; end;
  begin update invoices set snapshot = '{}'::jsonb where id = id1; m := m || 'snapshot'; exception when others then if sqlerrm like 'ISSUED_DOCUMENT_IMMUTABLE%' then null; else m := m || sqlerrm; end if; end;
  begin update invoices set number = 'X' where id = id1; m := m || 'number'; exception when others then if sqlerrm like 'ISSUED_DOCUMENT_IMMUTABLE%' then null; else m := m || sqlerrm; end if; end;
  begin update invoices set bill_to = '{"name":"q"}'::jsonb where id = id1; m := m || 'bill_to'; exception when others then if sqlerrm like 'ISSUED_DOCUMENT_IMMUTABLE%' then null; else m := m || sqlerrm; end if; end;
  begin update invoices set doc_kind = 'credit_note' where id = id1; m := m || 'doc_kind'; exception when others then if sqlerrm like 'ISSUED_DOCUMENT_IMMUTABLE%' then null; else m := m || sqlerrm; end if; end;
  select id into cn from invoices where credit_note_of = pg_temp.t_id('inv1');
  begin update invoices set total_halalas = 1 where id = cn; m := m || 'credit_note'; exception when others then if sqlerrm like 'ISSUED_DOCUMENT_IMMUTABLE%' then null; else m := m || sqlerrm; end if; end;
  insert into kv values ('immut', coalesce(array_to_string(m, ','), ''));
end $$;
insert into res select 'T17 every attempted in-place write is refused (total, status, snapshot, number, bill_to, doc_kind, credit note)', (select v from kv where k='immut')='', (select v from kv where k='immut');
-- T17b the untouched baseline cancellation of a never-corrected issued invoice still works (its policy is not decided here), and the cancelled row is then frozen
do $$ declare m text; begin
  perform pg_temp.login('a0000000-0000-0000-0000-000000000001');
  begin perform fn_cancel_invoice(pg_temp.t_id('inv4'), 'baseline cancel'); m := 'ok'; exception when others then m := sqlerrm; end;
  begin update invoices set cancel_reason = 'changed' where id = pg_temp.t_id('inv4'); m := m || '/changed'; exception when others then m := m || '/frozen'; end;
  insert into kv values ('cancel_plain', m);
end $$;
insert into res select 'T17b cancellation creates only linked credit note, original immutable, no replacement', (select v from kv where k='cancel_plain')='ok/frozen' and (select status from invoices where id=pg_temp.t_id('inv4'))='issued' and (select count(*) from invoices where credit_note_of=pg_temp.t_id('inv4'))=1 and not exists(select 1 from invoices where replaces_invoice_id=pg_temp.t_id('inv4')), (select v from kv where k='cancel_plain');
do $$ declare m text; begin
 begin perform fn_cancel_invoice(pg_temp.t_id('inv4'),'repeat');m:='allowed';exception when others then m:=sqlerrm;end;
 insert into res values('T17c repeat cancel refuses with one credit note',m='INVOICE_ALREADY_CORRECTED' and (select count(*) from invoices where credit_note_of=pg_temp.t_id('inv4'))=1,m);
end $$;
-- T18 e_invoice_ref may be set once from null and never changed
do $$ declare a text; b text; begin
  update invoices set e_invoice_ref = 'REF-1' where id = pg_temp.t_id('inv3');
  begin update invoices set e_invoice_ref = 'REF-2' where id = pg_temp.t_id('inv3'); a := 'changed'; exception when others then a := 'refused'; end;
  insert into kv values ('eref', a);
end $$;
insert into res select 'T18 e_invoice_ref set once from null, a second change refused', (select v from kv where k='eref')='refused' and (select e_invoice_ref from invoices where id=pg_temp.t_id('inv3'))='REF-1', '';
-- T19 a signed-in caller cannot write the table directly (RLS has only a select policy)
set role authenticated;
select pg_temp.login('a0000000-0000-0000-0000-000000000001');
do $$ declare n int; begin
  begin update invoices set total_halalas = 1 where id = pg_temp.t_id('inv2'); get diagnostics n = row_count; exception when others then n := -1; end;
  insert into kv values ('direct_upd', n::text);
  begin delete from invoices where id = pg_temp.t_id('inv2'); get diagnostics n = row_count; exception when others then n := -1; end;
  insert into kv values ('direct_del', n::text);
end $$;
reset role;
insert into res select 'T19 direct UPDATE and DELETE by a signed-in caller touch no row', (select v from kv where k='direct_upd') in ('0','-1') and (select v from kv where k='direct_del') in ('0','-1') and exists (select 1 from invoices where id=pg_temp.t_id('inv2')), (select v from kv where k='direct_upd')||'/'||(select v from kv where k='direct_del');
-- T20 pair atomicity: when the replacement cannot be written, the credit note is rolled back with it
create function pg_temp.fail_rep() returns trigger language plpgsql as $$ begin if new.replaces_invoice_id is not null then raise exception 'TEST_FORCED_FAILURE'; end if; return new; end $$;
create trigger zz_test_fail before insert on invoices for each row execute function pg_temp.fail_rep();
insert into kv values ('docs2', pg_temp.docs(pg_temp.t_id('r2')));
set role authenticated;
create temp table neg as select * from pg_temp.corr('a0000000-0000-0000-0000-000000000001', jsonb_build_object('invoice_id', pg_temp.t_id('inv2'), 'reason', 'forced', 'bill_to', jsonb_build_object('name','n')));
grant all on neg to public;
reset role;
drop trigger zz_test_fail on invoices;
insert into res select 'T20 forced failure of the replacement leaves no credit note and no replacement', (select msg from neg) like '%TEST_FORCED_FAILURE%' and pg_temp.docs(pg_temp.t_id('r2'))=(select v from kv where k='docs2') and pg_temp.snap(pg_temp.t_id('inv2')) is not null, (select msg from neg);
-- T21 uniqueness: one credit note and one replacement per original, enforced by the table
do $$ declare m text; begin
  begin insert into invoices(organization_id, branch_id, reservation_id, number, scope, origin, bill_to, snapshot, subtotal_halalas, tax_halalas, total_halalas, doc_kind, credit_note_of)
    select organization_id, branch_id, reservation_id, 'DUP-CN', scope, 'credit_note', bill_to, snapshot, subtotal_halalas, tax_halalas, total_halalas, 'credit_note', id from invoices where id = pg_temp.t_id('inv1');
    m := 'inserted'; exception when unique_violation then m := 'refused'; end;
  begin insert into invoices(organization_id, branch_id, reservation_id, number, scope, origin, bill_to, snapshot, subtotal_halalas, tax_halalas, total_halalas, replaces_invoice_id)
    select organization_id, branch_id, reservation_id, 'DUP-REP', scope, origin, bill_to, snapshot, subtotal_halalas, tax_halalas, total_halalas, id from invoices where id = pg_temp.t_id('inv1');
    m := m || '/inserted'; exception when unique_violation then m := m || '/refused'; end;
  insert into kv values ('uniq', m);
end $$;
insert into res select 'T21 a second credit note or a second replacement for one original is refused by the table', (select v from kv where k='uniq')='refused/refused', (select v from kv where k='uniq');
-- T22 the stay detail shows the derived state
set role authenticated;
select pg_temp.login('a0000000-0000-0000-0000-000000000001');
create temp table det as select fn_reservation_detail(pg_temp.t_id('r1')) as d; grant all on det to public;
reset role;
insert into res select 'T22 stay detail: original credited=true, replacement links it, charges invoiced once',
  (select bool_or((x->>'credited')::boolean and x->>'id'=pg_temp.t_id('inv1')::text) from det, jsonb_array_elements(d->'invoices') x)
  and (select bool_or(x->>'replaces_invoice_id'=pg_temp.t_id('inv1')::text) from det, jsonb_array_elements(d->'invoices') x)
  and (select bool_and((c->>'invoiced_halalas')::bigint = (c->>'total_halalas')::bigint) from det, jsonb_array_elements(d->'charges') c where (c->>'total_halalas')::bigint <> 0), '';
-- ---------------------------------------------------------------- name-only correction keeps the original amounts; recompute is explicit
create function pg_temp.dbg(k text) returns text language sql security definer as $$ select v from kv where k=$1 $$;
create temp table ver(v int); grant all on ver to public;
insert into ver select version from reservations where id = pg_temp.t_id('r5');
set role authenticated;
select pg_temp.login('a0000000-0000-0000-0000-000000000001');
select fn_staff_adjust_price(pg_temp.t_id('r5'), 'adjustment', -2000, 'تسوية', 'تعويض عن عطل', (select v from ver)) as adj;
reset role;
-- the stay is now 20.00 lower than the invoice (a late change); a name-only correction must not pick it up
insert into kv values ('r5_total', (select total_halalas::text from invoices where id=pg_temp.t_id('inv5')));
set role authenticated;
create temp table nm as select * from pg_temp.corr('a0000000-0000-0000-0000-000000000001', jsonb_build_object('invoice_id', pg_temp.t_id('inv5'), 'reason', 'اسم فقط', 'bill_to', jsonb_build_object('name','اسم صحيح')));
grant all on nm to public;
reset role;
insert into res select 'T23 name-only correction: replacement total and lines equal the original, the late change is NOT swept in',
  (select st from nm)='ok' and (select total_halalas::text from invoices where id=((select j from nm)->>'id')::uuid)=(select v from kv where k='r5_total')
  and (select snapshot->'lines' from invoices where id=((select j from nm)->>'id')::uuid)=(select snapshot->'lines' from invoices where id=pg_temp.t_id('inv5'))
  and (select total_halalas::text from invoices where id=((select j from nm)->>'credit_note_id')::uuid)=(select v from kv where k='r5_total'),
  (select st||' '||msg from nm);
insert into res select 'T24 the late change is still open for a later invoice or an explicit recompute (uninvoiced value is the -20.00)', (select fn_uninvoiced_value(pg_temp.t_id('r5')))= -2000, (select fn_uninvoiced_value(pg_temp.t_id('r5'))::text);
set role authenticated;
create temp table rc as select * from pg_temp.corr('a0000000-0000-0000-0000-000000000001', jsonb_build_object('invoice_id', ((select j from nm)->>'id')::uuid, 'reason', 'تضمين التسوية', 'recompute', true));
grant all on rc to public;
reset role;
insert into res select 'T25 explicit recompute: the replacement carries the stay as it is now (20.00 lower), nothing left uninvoiced',
  (select st from rc)='ok' and (select (j->>'total_halalas')::bigint from rc) = (select v::bigint from kv where k='r5_total') - 2000 and (select fn_uninvoiced_value(pg_temp.t_id('r5')))=0, (select st||' '||msg||' '||coalesce(j::text,'') from rc);
-- ---------------------------------------------------------------- who may correct (the credit note's authority AND the old invoice.edit capability)
create function pg_temp.who(uid text, ik text default 'inv6') returns text language plpgsql as $$
declare j jsonb;
begin
  perform pg_temp.login(uid);
  begin j := fn_staff_correct_invoice(jsonb_build_object('invoice_id', pg_temp.t_id(ik), 'reason', 'role matrix', 'bill_to', jsonb_build_object('name','اسم صحيح'))); return 'ok';
  exception when others then return sqlstate||' '||sqlerrm; end;
end $$;
set role authenticated;
create temp table who as select 'owner' w, pg_temp.who('a0000000-0000-0000-0000-000000000001','inv7') r
 union all select 'legacy_manager', pg_temp.who('f1660000-0000-4000-9000-000000000002','inv8')
 union all select 'ind_manager_delete', pg_temp.who('f1660000-0000-4000-9000-000000000007','inv9')
 union all select 'ind_supervisor_delete', pg_temp.who('f1660000-0000-4000-9000-00000000000a','inv10')
 union all select 'ind_manager_cap_and_delete', pg_temp.who('f1660000-0000-4000-9000-000000000008','inv11')
 union all select 'ind_manager_add_only', pg_temp.who('f1660000-0000-4000-9000-000000000003')
 union all select 'legacy_supervisor', pg_temp.who('f1660000-0000-4000-9000-000000000004')
 union all select 'legacy_finance', pg_temp.who('f1660000-0000-4000-9000-000000000005')
 union all select 'legacy_housekeeping', pg_temp.who('f1660000-0000-4000-9000-000000000006')
 union all select 'disabled_row_supervisor', pg_temp.who('f1660000-0000-4000-9000-00000000000b')
 union all select 'inactive_manager', pg_temp.who('f1660000-0000-4000-9000-00000000000c')
 union all select 'ind_delete_no_view', pg_temp.who('f1660000-0000-4000-9000-00000000000d')
 union all select 'ind_view_only', pg_temp.who('f1660000-0000-4000-9000-00000000000e')
 union all select 'ind_other_hotel', pg_temp.who('f1660000-0000-4000-9000-00000000000f')
 union all select 'manager_other_branch', pg_temp.who('f1660000-0000-4000-9000-000000000009');
grant all on who to public;
reset role;
create function pg_temp.wrote(rk text, sid text) returns text language sql security definer as $$
  select pg_temp.docs(pg_temp.t_id(rk))||' cn_by_'||(select count(*) from invoices where reservation_id=pg_temp.t_id(rk) and doc_kind='credit_note' and issued_by=sid::uuid)
    ||' review_'||(select count(*) from review_items where kind='invoice_corrected' and reservation_id=pg_temp.t_id(rk)) $$;
-- Authority (LOCAL CANDIDATE gate, pending the policy decision): individual mode = the page delete grant decides; legacy mode = role template owner/manager.
-- Permitted users each perform a REAL correction on their own invoice: a credit note and a replacement exist, issued by that user, with one review item.
insert into res select 'T26 permitted: owner, legacy manager, individual manager (page delete), individual supervisor (page delete), individual manager (page delete + edit + invoice.edit grant) each wrote one credit note + one replacement (invoices 2, credit notes 1) as themselves with one review item',
  (select count(*) from who where w in ('owner','legacy_manager','ind_manager_delete','ind_supervisor_delete','ind_manager_cap_and_delete') and r='ok')=5
  and pg_temp.wrote('r7','10000000-0000-0000-0000-000000000001')='2/1 cn_by_1 review_1'
  and pg_temp.wrote('r8','f1660000-0000-4000-8000-000000000002')='2/1 cn_by_1 review_1'
  and pg_temp.wrote('r9','f1660000-0000-4000-8000-000000000007')='2/1 cn_by_1 review_1'
  and pg_temp.wrote('r10','f1660000-0000-4000-8000-00000000000a')='2/1 cn_by_1 review_1'
  and pg_temp.wrote('r11','f1660000-0000-4000-8000-000000000008')='2/1 cn_by_1 review_1',
  (select string_agg(w||'='||left(r,30), '; ') from who) || ' | ' || pg_temp.wrote('r7','10000000-0000-0000-0000-000000000001') || ' | ' || pg_temp.wrote('r8','f1660000-0000-4000-8000-000000000002');
insert into res select 'T26b refusals are distinct: individual add-only = page delete denied; legacy supervisor, finance, housekeeping = role refused; other-branch manager = branch refused; a disabled page-access row is legacy (grants ignored, role refused); an inactive user is refused',
  (select r from who where w='ind_manager_add_only') like '42501%page /staff/payments action delete%'
  and (select r from who where w='legacy_supervisor') like '42501%requires one of%'
  and (select r from who where w='legacy_finance') like '42501%requires one of%'
  and (select r from who where w='legacy_housekeeping') like '42501%requires one of%'
  and (select r from who where w='manager_other_branch') like '42501%branch not permitted%'
  and (select r from who where w='disabled_row_supervisor') like '42501%requires one of%'
  and (select r from who where w='inactive_manager') like '42501%'
  and (select r from who where w='ind_delete_no_view') like '42501%page /staff/payments action delete%'
  and (select r from who where w='ind_view_only') like '42501%page /staff/payments action delete%'
  and (select r from who where w='ind_other_hotel') like '42501%',
  (select string_agg(w||'='||left(r,60), '; ') from who where r<>'ok');
-- T26c owner decision A2: cancel follows the same authority as correction (payments delete permission; owner always; legacy owner/manager)
create function pg_temp.whoc(uid text, ik text default 'inv6') returns text language plpgsql as $$
begin
  perform pg_temp.login(uid);
  begin perform fn_cancel_invoice(pg_temp.t_id(ik), 'role matrix cancel'); return 'ok';
  exception when others then return sqlstate||' '||sqlerrm; end;
end $$;
set role authenticated;
create temp table whoc as select 'owner' w, pg_temp.whoc('a0000000-0000-0000-0000-000000000001','inv12') r
 union all select 'legacy_manager', pg_temp.whoc('f1660000-0000-4000-9000-000000000002','inv13')
 union all select 'ind_manager_delete', pg_temp.whoc('f1660000-0000-4000-9000-000000000007','inv14')
 union all select 'ind_supervisor_delete', pg_temp.whoc('f1660000-0000-4000-9000-00000000000a','inv15')
 union all select 'ind_manager_cap_and_delete', pg_temp.whoc('f1660000-0000-4000-9000-000000000008','inv16')
 union all select 'ind_manager_add_only', pg_temp.whoc('f1660000-0000-4000-9000-000000000003')
 union all select 'legacy_supervisor', pg_temp.whoc('f1660000-0000-4000-9000-000000000004')
 union all select 'legacy_finance', pg_temp.whoc('f1660000-0000-4000-9000-000000000005')
 union all select 'legacy_housekeeping', pg_temp.whoc('f1660000-0000-4000-9000-000000000006')
 union all select 'disabled_row_supervisor', pg_temp.whoc('f1660000-0000-4000-9000-00000000000b')
 union all select 'inactive_manager', pg_temp.whoc('f1660000-0000-4000-9000-00000000000c')
 union all select 'ind_delete_no_view', pg_temp.whoc('f1660000-0000-4000-9000-00000000000d')
 union all select 'ind_view_only', pg_temp.whoc('f1660000-0000-4000-9000-00000000000e')
 union all select 'ind_other_hotel', pg_temp.whoc('f1660000-0000-4000-9000-00000000000f')
 union all select 'manager_other_branch', pg_temp.whoc('f1660000-0000-4000-9000-000000000009');
grant all on whoc to public;
reset role;
insert into res select 'T26c cancel allowed for owner, legacy manager, and individual staff holding payments delete (manager, supervisor, manager with edit and invoice.edit grants), same set as correction',
  (select count(*) from whoc where w in ('owner','legacy_manager','ind_manager_delete','ind_supervisor_delete','ind_manager_cap_and_delete') and r='ok')=5
  and (select count(*) from invoices where doc_kind='credit_note' and credit_note_of in (pg_temp.t_id('inv12'),pg_temp.t_id('inv13'),pg_temp.t_id('inv14'),pg_temp.t_id('inv15'),pg_temp.t_id('inv16')))=5,
  (select string_agg(w||'='||r,'; ') from whoc where r<>'ok');
insert into res select 'T26d cancel refused exactly where correction is refused (same result class per user)',
  (select count(*) from whoc c join who k using (w) where c.r<>'ok' and left(c.r,5)=left(k.r,5) and k.r<>'ok')=(select count(*) from who where r<>'ok' and w not in ('owner','legacy_manager','ind_manager_delete','ind_supervisor_delete','ind_manager_cap_and_delete')),
  (select string_agg(c.w||' cancel='||left(c.r,60)||' | correct='||left(k.r,60),'; ') from whoc c join who k using (w) where c.r<>'ok');
insert into res select 'T26d2 the allowed set for cancel equals the allowed set for correction, user by user (all 15 users compared, none skipped)',
  (select count(*) from whoc)=(select count(*) from who) and not exists (select 1 from whoc c full join who k using (w) where (c.r='ok') is distinct from (k.r='ok')) and (select count(*) from whoc where r='ok')=5, (select string_agg(w,',') from whoc where r='ok');
insert into res select 'T26e individual add-only manager is refused for cancel by the page delete gate, legacy supervisor by the role gate',
  (select r from whoc where w='ind_manager_add_only') like '42501%page%delete%' and (select r from whoc where w='legacy_supervisor') like '42501%requires one of%', (select r from whoc where w in ('ind_manager_add_only','legacy_supervisor') limit 1);
insert into res select 'T27 the refused attempts wrote nothing (inv6: one invoice, no credit note, no replacement)', pg_temp.docs(pg_temp.t_id('r6'))='1/0', pg_temp.docs(pg_temp.t_id('r6'));
-- T28 the two audit actions of a correction read in Arabic in the log (fn_audit_action_label chains the new small function once)
insert into res select 'T28 audit labels: invoice.credit_note and invoice.corrected have Arabic labels through fn_audit_action_label; the function is chained exactly once',
  fn_audit_action_label('invoice.credit_note') = 'إصدار إشعار دائن لفاتورة' and fn_audit_action_label('invoice.corrected') = 'تصحيح فاتورة بإشعار دائن وفاتورة بديلة'
  and (select (length(pg_get_functiondef('fn_audit_action_label(text)'::regprocedure)) - length(replace(pg_get_functiondef('fn_audit_action_label(text)'::regprocedure), 'fn_audit_invoice_correction_label(p_action)', ''))) / length('fn_audit_invoice_correction_label(p_action)')) = 1,
  fn_audit_action_label('invoice.corrected');
insert into res select 'T28b capability usage: money.invoices lists the two correction actions once each (catalog function edited once)', (select actions from fn_capability_catalog() where code = 'money.invoices') @> array['invoice.credit_note','invoice.corrected'] and (select cardinality(actions) from fn_capability_catalog() where code = 'money.invoices') = 5, (select actions::text from fn_capability_catalog() where code = 'money.invoices');
-- T29..T31 a correction chain is never left in part (the finance review's purge finding). The five documents of the chain of r1
-- (original, credit note, replacement, credit note, replacement) are backdated as test setup (the immutability trigger is
-- switched off for that and back to ENABLE ALWAYS); every case runs in a sub-block that is rolled back.
create function pg_temp.chain_case(p_case text) returns text language plpgsql security definer as $f$
declare rv uuid := pg_temp.t_id('r1'); d date := (now() at time zone 'Asia/Riyadh')::date; n int := 0; x record; r jsonb; msg text; org uuid; br uuid; cnt int;
begin
  select organization_id, branch_id into org, br from reservations where id = rv;
  begin
    alter table invoices disable trigger zz_invoice_immutable;
    update reservations set status = 'closed', check_in = d - 8, check_out = d - 6 where id = rv;
    for x in select id from invoices where reservation_id = rv order by number loop
      update invoices set issued_at = (d - 10 + n)::timestamptz + interval '12 hours' where id = x.id; n := n + 1; end loop;
    update financial_vouchers set occurred_at = (d - 10)::timestamptz + interval '12 hours' where reservation_id = rv;
    alter table invoices enable always trigger zz_invoice_immutable;
    set constraints all immediate;
    if p_case = 'purge_suffix' then
      r := fn_purge_run(org, br, d - 8, d - 6, array['finance']);
      select count(*) into cnt from invoices where reservation_id = rv;
      msg := 'deleted=' || (r->>'invoices') || ' left=' || cnt;
    elsif p_case = 'purge_prefix' then
      r := fn_purge_run(org, br, d - 10, d - 8, array['finance']);
      select count(*) into cnt from invoices where reservation_id = rv;
      msg := 'deleted=' || (r->>'invoices') || ' left=' || cnt;
    elsif p_case = 'purge_whole' then
      r := fn_purge_run(org, br, d - 10, d - 6, array['finance']);
      select count(*) into cnt from invoices where reservation_id = rv;
      msg := 'deleted=' || (r->>'invoices') || ' left=' || cnt;
    elsif p_case = 'del_cn1' then delete from invoices where reservation_id = rv and doc_kind = 'credit_note' and number = (select min(number) from invoices where reservation_id = rv and doc_kind = 'credit_note'); msg := 'deleted';
    elsif p_case = 'del_last' then delete from invoices where id = (select id from invoices where reservation_id = rv order by number desc limit 1); msg := 'deleted';
    elsif p_case = 'del_suffix' then delete from invoices where reservation_id = rv and number >= (select min(number) from invoices where reservation_id = rv and doc_kind = 'invoice' and replaces_invoice_id is not null); msg := 'deleted';
    elsif p_case = 'del_balanced' then delete from invoices where reservation_id = rv and number >= (select max(number) from invoices where reservation_id = rv and doc_kind = 'credit_note'); msg := 'deleted';
    elsif p_case = 'del_descendants' then delete from invoices where reservation_id = rv and number > (select min(number) from invoices where reservation_id = rv); msg := 'deleted';
    elsif p_case = 'del_credits' then delete from invoices where reservation_id = rv and doc_kind = 'credit_note'; msg := 'deleted';
    elsif p_case = 'del_orig' then delete from invoices where id = (select id from invoices where reservation_id = rv order by number limit 1); msg := 'deleted';
    elsif p_case = 'del_all' then delete from invoices where reservation_id = rv; select count(*) into cnt from invoices where reservation_id = rv; msg := 'deleted left=' || cnt;
    end if;
    raise exception 'RB';
  exception when others then
    if sqlerrm <> 'RB' then msg := 'REFUSED ' || sqlstate || ' ' || sqlerrm; end if;
  end;
  return msg;
end $f$;
insert into res select 'T29 purge: a window holding only the newer documents of the chain deletes none of them (chain stays whole)', pg_temp.chain_case('purge_suffix') = 'deleted=0 left=5', pg_temp.chain_case('purge_suffix');
insert into res select 'T29b purge: a window holding only the older documents deletes none of them either', pg_temp.chain_case('purge_prefix') = 'deleted=0 left=5', pg_temp.chain_case('purge_prefix');
insert into res select 'T30 purge: a window holding the whole chain deletes all five together', pg_temp.chain_case('purge_whole') = 'deleted=5 left=0', pg_temp.chain_case('purge_whole');
insert into res select 'T31b balanced and terminal deletions that would resurrect an earlier document are refused: the latest credit note with its replacement, every document except the original, all credit notes alone, the original alone',
  pg_temp.chain_case('del_balanced') like 'REFUSED 23514 INVOICE_CHAIN_PARTIAL%' and pg_temp.chain_case('del_descendants') like 'REFUSED 23514 INVOICE_CHAIN_PARTIAL%'
  and pg_temp.chain_case('del_credits') like 'REFUSED 23514 INVOICE_CHAIN_PARTIAL%' and pg_temp.chain_case('del_orig') like 'REFUSED 23503%',
  pg_temp.chain_case('del_balanced') || ' | ' || pg_temp.chain_case('del_descendants') || ' | ' || pg_temp.chain_case('del_credits') || ' | ' || pg_temp.chain_case('del_orig');
insert into res select 'T31 direct delete paths: a credit note alone, the last replacement alone, the newer documents alone are refused with INVOICE_CHAIN_PARTIAL; all five in one statement pass',
  pg_temp.chain_case('del_cn1') like 'REFUSED 23514 INVOICE_CHAIN_PARTIAL%' and pg_temp.chain_case('del_last') like 'REFUSED 23514 INVOICE_CHAIN_PARTIAL%'
  and pg_temp.chain_case('del_suffix') like 'REFUSED 23514 INVOICE_CHAIN_PARTIAL%' and pg_temp.chain_case('del_all') = 'deleted left=0',
  pg_temp.chain_case('del_cn1') || ' | ' || pg_temp.chain_case('del_last') || ' | ' || pg_temp.chain_case('del_suffix') || ' | ' || pg_temp.chain_case('del_all');
-- Credit-only cancellation is a two-document chain: purge whole or not at all.
create function pg_temp.cancel_chain_case(p_whole boolean,p_direct boolean default false) returns text language plpgsql security definer as $f$
declare rv uuid:=pg_temp.t_id('r4');d date:=(now() at time zone 'Asia/Riyadh')::date; org uuid;br uuid;r jsonb;msg text;
begin
 select organization_id,branch_id into org,br from reservations where id=rv;
 begin
  alter table invoices disable trigger zz_invoice_immutable;
  update reservations set status='closed',check_in=d-8,check_out=d-6 where id=rv;
  update invoices set issued_at=(case when doc_kind='invoice' then d-10 else d-9 end)::timestamptz+interval '12 hours' where reservation_id=rv;
  alter table invoices enable always trigger zz_invoice_immutable;
  set constraints all immediate;
  if p_direct then delete from invoices where reservation_id=rv and doc_kind='credit_note';
  else r:=fn_purge_run(org,br,d-10,case when p_whole then d-8 else d-9 end,array['finance']);end if;
  select count(*)::text into msg from invoices where reservation_id=rv;
  raise exception 'RB';
 exception when others then if sqlerrm<>'RB' then msg:=sqlstate||' '||sqlerrm;end if;end;
 return msg;
end $f$;
insert into res select 'T32 credit-only purge keeps partial window',pg_temp.cancel_chain_case(false)='2',pg_temp.cancel_chain_case(false);
insert into res select 'T33 credit-only purge removes whole pair',pg_temp.cancel_chain_case(true)='0',pg_temp.cancel_chain_case(true);
insert into res select 'T34 credit-only direct partial delete refused',pg_temp.cancel_chain_case(false,true) like '23514 INVOICE_CHAIN_PARTIAL%',pg_temp.cancel_chain_case(false,true);
select case when ok then 'PASS' else 'FAIL' end as result, name, left(detail,400) as detail from res order by name;
select 'TOTAL', count(*) filter (where ok) as passed, count(*) as total from res;
do $$ begin if exists (select 1 from res where not ok) then raise exception 'INVOICE CORRECTION 0166 TESTS FAILED'; end if; end $$;
rollback;
