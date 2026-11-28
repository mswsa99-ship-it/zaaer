-- 0142/0143: fn_staff_set_company_tax validates the company VAT pattern and the national address, guards role,
-- branch and version; fn_reservation_detail masks the company tax fields (with the money fields) from roles that
-- do not see money. Only unit/e2e mirrors existed; no SQL test called either. Synthetic, rolled back.
begin;
\set ON_ERROR_STOP off
create temp table test_results(name text, ok boolean, detail text);
grant all on test_results to public;
create temp table ids(k text primary key, v uuid);
grant all on ids to public;
create or replace function t_login(p_uid uuid, p_email text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', p_uid::text, false);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', p_uid, 'email', p_email)::text, false);
end $$;
create or replace function t_record(p_name text, p_ok boolean, p_detail text default null) returns void language sql security definer as $$
  insert into test_results values (p_name, p_ok, p_detail);
$$;
create or replace function t_id(p_k text) returns uuid language sql security definer as $$ select v from ids where k = p_k $$;
create or replace function t_fails(p_sql text, p_like text) returns text language plpgsql as $$
begin
  execute p_sql;
  return 'accepted';
exception when others then
  return case when sqlerrm like p_like then 'ok' else sqlerrm end;
end $$;
create or replace function t_today(p uuid) returns date language sql security definer as $$ select fn_branch_today(p) $$;
create or replace function t_ct_ver(p uuid) returns int language sql security definer as $$ select version from reservations where id = p $$;

-- ---------------------------------------------------------------- fixtures (the owner): a stay on the canonical branch «010»
select t_login('a0000000-0000-0000-0000-000000000001', 'owner@test.local');
set role authenticated;
do $$ declare r jsonb; bha uuid := '00000000-0000-0000-0000-000000000010'; cat uuid; begin
  r := fn_admin_upsert_room_category(jsonb_build_object('branch_id', bha, 'name_ar', 'غرفة الشركة', 'base_price_halalas', 20000)); cat := (r->>'id')::uuid;
  perform fn_admin_upsert_room(jsonb_build_object('branch_id', bha, 'category_id', cat, 'room_number', '931'));
  r := fn_staff_create_reservation(jsonb_build_object('branch_id', bha, 'category_id', cat, 'check_in', (t_today(bha) + 100)::text,
         'check_out', (t_today(bha) + 101)::text, 'guest_phone', '0551000201', 'guest_name', 'ضيف الشركة', 'source_id', '00000000-0000-0000-0000-000000000021'));
  insert into ids values ('bha', bha), ('res', (r->>'id')::uuid);
exception when others then perform t_record('CT90 fixture', false, sqlerrm); end $$;
reset role;

select t_login('a0000000-0000-0000-0000-000000000001', 'owner@test.local');
set role authenticated;
do $$ declare res uuid := t_id('res'); ok jsonb; d jsonb; v0 int := t_ct_ver(t_id('res')); addr jsonb := '{"street":"شارع الملك فهد","city":"الرياض","district":"العليا","building_number":"1234","postal_code":"12345"}'::jsonb; begin
  ok := fn_staff_set_company_tax(res, '300000000000003', addr, '12345', v0);
  d := fn_reservation_detail(res)->'reservation';
  perform t_record('CT01 the owner saves a well-formed VAT and full national address at the expected version; the version moves and the detail shows them',
    (ok->>'ok')::boolean and t_ct_ver(res) = v0 + 1 and d->>'company_vat_number' = '300000000000003' and d->'company_address'->>'city' = 'الرياض' and d->>'company_po_box' = '12345', ok::text);
  perform t_record('CT02 the VAT pattern is enforced: wrong start digit, wrong length and non-digits are refused',
    t_fails(format('select fn_staff_set_company_tax(%L, %L, null, null, %s)', res, '200000000000002', t_ct_ver(res)), 'VALIDATION: vat_number%') = 'ok'
    and t_fails(format('select fn_staff_set_company_tax(%L, %L, null, null, %s)', res, '30000000000003', t_ct_ver(res)), 'VALIDATION: vat_number%') = 'ok'
    and t_fails(format('select fn_staff_set_company_tax(%L, %L, null, null, %s)', res, '3abcdefghijkl3', t_ct_ver(res)), 'VALIDATION: vat_number%') = 'ok', null);
  perform t_record('CT03 the national address is checked on the enforced parts: a short building number is refused',
    t_fails(format('select fn_staff_set_company_tax(%L, null, %L::jsonb, null, %s)', res, '{"street":"x","city":"y","district":"z","building_number":"123","postal_code":"12345"}', t_ct_ver(res)), 'VALIDATION: company_address%') = 'ok', null);
  perform t_record('CT03b a national address with no postal code, or no building number, is refused (D-0142-1: the DB checks must agree with the form)',
    t_fails(format('select fn_staff_set_company_tax(%L, null, %L::jsonb, null, %s)', res, '{"street":"x","city":"y","district":"z","building_number":"1234"}', t_ct_ver(res)), 'VALIDATION: company_address%') = 'ok'
    and t_fails(format('select fn_staff_set_company_tax(%L, null, %L::jsonb, null, %s)', res, '{"street":"x","city":"y","district":"z","postal_code":"12345"}', t_ct_ver(res)), 'VALIDATION: company_address%') = 'ok', null);
  -- CT03c and CT03d change the row and read it back, so each step is its own statement (a function called twice inside ONE
  -- expression sees the version and the row as they were when that statement began, which would fake a version conflict)
  declare rej_empty text; rej_pad text; rej_nl text; ok2 jsonb; ok3 jsonb; po_long text; po_cleared text; ok4 jsonb; po_only text; vat_only text; begin
    rej_empty := t_fails(format('select fn_staff_set_company_tax(%L, null, null, %L, %s)', res, '', t_ct_ver(res)), 'VALIDATION: po_box%');
    rej_pad := t_fails(format('select fn_staff_set_company_tax(%L, null, null, %L, %s)', res, ' 12', t_ct_ver(res)), 'VALIDATION: po_box%');
    rej_nl := t_fails(format('select fn_staff_set_company_tax(%L, null, null, %L, %s)', res, E'1\n2', t_ct_ver(res)), 'VALIDATION: po_box%');
    ok2 := fn_staff_set_company_tax(res, null, null, 'ص.ب ' || repeat('x', 60), t_ct_ver(res));
    po_long := fn_reservation_detail(res)->'reservation'->>'company_po_box';
    ok3 := fn_staff_set_company_tax(res, '300000000000003', addr, null, t_ct_ver(res));
    po_cleared := fn_reservation_detail(res)->'reservation'->>'company_po_box';
    perform t_record('CT03c the P.O. box is free text: padded spaces, an empty string and a newline are refused, long and non-numeric text is accepted; null clears it',
      rej_empty = 'ok' and rej_pad = 'ok' and rej_nl = 'ok' and (ok2->>'ok')::boolean and length(po_long) = 64 and (ok3->>'ok')::boolean and po_cleared is null,
      format('empty=%s pad=%s nl=%s ok2=%s len=%s ok3=%s cleared=%s', rej_empty, rej_pad, rej_nl, ok2, length(po_long), ok3, coalesce(po_cleared, 'NULL')));
    ok4 := fn_staff_set_company_tax(res, '300000000000003', null, '4321', t_ct_ver(res));
    po_only := fn_reservation_detail(res)->'reservation'->>'company_po_box';
    vat_only := fn_reservation_detail(res)->'reservation'->>'company_vat_number';
    perform t_record('CT03d VAT and P.O. box alone are enough: no national address is needed',
      (ok4->>'ok')::boolean and po_only = '4321' and vat_only = '300000000000003' and fn_reservation_detail(res)->'reservation'->'company_address' = 'null'::jsonb,
      format('ok4=%s po=%s vat=%s', ok4, coalesce(po_only, 'NULL'), coalesce(vat_only, 'NULL')));
  end;
  perform t_record('CT04 the strict version guard names its errors',
    t_fails(format('select fn_staff_set_company_tax(%L, null, null, null, %s)', res, t_ct_ver(res) + 5), 'VERSION_CONFLICT%') = 'ok'
    and t_fails(format('select fn_staff_set_company_tax(%L, null, null, null, null)', res), 'VERSION_REQUIRED%') = 'ok', null);
exception when others then perform t_record('CT91 setter checks unexpected error', false, sqlerrm); end $$;
reset role;

-- 0157 compatibility: the currently served client calls the 4 NAMED-argument form (no p_po_box). It must keep working,
-- must not clear the P.O. box, and must go through the same role, version and validation checks as the 5-argument form.
select t_login('a0000000-0000-0000-0000-000000000001', 'owner@test.local');
set role authenticated;
do $$ declare res uuid := t_id('res'); a jsonb; b jsonb; c jsonb; po_a text; po_b text; po_c text; vat_b text; v_before int; v_after int;
  e_missing text; e_stale text; e_vat text; e_new_vat text; begin
  a := fn_staff_set_company_tax(p_reservation := res, p_vat := '300000000000003', p_address := null, p_po_box := '9876', p_expected_version := t_ct_ver(res));
  po_a := fn_reservation_detail(res)->'reservation'->>'company_po_box';
  v_before := t_ct_ver(res);
  b := fn_staff_set_company_tax(p_reservation := res, p_vat := '300000000000013', p_address := null, p_expected_version := v_before);   -- the OLD client's call
  po_b := fn_reservation_detail(res)->'reservation'->>'company_po_box';
  vat_b := fn_reservation_detail(res)->'reservation'->>'company_vat_number';
  v_after := t_ct_ver(res);
  perform t_record('CT08 the old 4-named-argument call resolves, changes the VAT, moves the version by one, and KEEPS the current P.O. box',
    (a->>'ok')::boolean and po_a = '9876' and (b->>'ok')::boolean and po_b = '9876' and vat_b = '300000000000013' and v_after = v_before + 1,
    format('po_a=%s po_b=%s vat_b=%s v_before=%s v_after=%s', coalesce(po_a,'NULL'), coalesce(po_b,'NULL'), coalesce(vat_b,'NULL'), v_before, v_after));
  c := fn_staff_set_company_tax(p_reservation := res, p_vat := '300000000000003', p_address := null, p_po_box := null, p_expected_version := t_ct_ver(res));   -- the NEW 5-named call
  po_c := fn_reservation_detail(res)->'reservation'->>'company_po_box';
  perform t_record('CT09 the new 5-named-argument call resolves to the 5-argument form and can clear the P.O. box',
    (c->>'ok')::boolean and po_c is null, format('po_c=%s', coalesce(po_c, 'NULL')));
  perform fn_staff_set_company_tax(p_reservation := res, p_vat := null, p_address := null, p_po_box := '5555', p_expected_version := t_ct_ver(res));
  e_missing := t_fails(format('select fn_staff_set_company_tax(p_reservation := %L, p_vat := null, p_address := null)', res), 'VERSION_REQUIRED%');
  e_stale := t_fails(format('select fn_staff_set_company_tax(p_reservation := %L, p_vat := null, p_address := null, p_expected_version := %s)', res, t_ct_ver(res) + 5), 'VERSION_CONFLICT%');
  e_vat := t_fails(format('select fn_staff_set_company_tax(p_reservation := %L, p_vat := %L, p_address := null, p_expected_version := %s)', res, '12345', t_ct_ver(res)), 'VALIDATION: vat_number%');
  perform t_record('CT10 the old call keeps the strict version guard (required, conflict) and the VAT validation',
    e_missing = 'ok' and e_stale = 'ok' and e_vat = 'ok', format('missing=%s stale=%s vat=%s', e_missing, e_stale, e_vat));
  e_new_vat := t_fails(format('select fn_staff_set_company_tax(p_reservation := %L, p_vat := null, p_address := null, p_po_box := %L, p_expected_version := %s)', res, E'1\n2', t_ct_ver(res)), 'VALIDATION: po_box%');
  perform t_record('CT10b the old call did not clear the P.O. box left by the previous step, and the 5-argument form still validates it',
    fn_reservation_detail(res)->'reservation'->>'company_po_box' = '5555' and e_new_vat = 'ok', format('po=%s new_vat=%s', coalesce(fn_reservation_detail(res)->'reservation'->>'company_po_box','NULL'), e_new_vat));
  perform fn_staff_set_company_tax(res, '300000000000003', null, '5555', t_ct_ver(res));   -- leave the VAT as CT07 below expects it
exception when others then perform t_record('CT94 compatibility checks unexpected error', false, sqlerrm); end $$;
reset role;

select t_login('a0000000-0000-0000-0000-000000000003', 'hk@test.local');
set role authenticated;
do $$ declare e text; e2 text; begin
  e := t_fails(format('select fn_staff_set_company_tax(p_reservation := %L, p_vat := %L, p_address := null, p_expected_version := %s)', t_id('res'), '300000000000003', t_ct_ver(t_id('res'))), 'FORBIDDEN%');
  e2 := t_fails(format('select fn_staff_set_company_tax(p_reservation := %L, p_vat := null, p_address := null, p_expected_version := 1)', gen_random_uuid()), 'FORBIDDEN%');
  perform t_record('CT11 housekeeping cannot write through the old 4-argument form either, and the role check comes before any reservation lookup (an unknown reservation is FORBIDDEN, not NOT_FOUND)', e = 'ok' and e2 = 'ok', format('known=%s unknown=%s', e, e2));
exception when others then perform t_record('CT95 old-form role check unexpected error', false, sqlerrm); end $$;
reset role;

do $$ declare n int; anon4 boolean; auth4 boolean; anon5 boolean; auth5 boolean; pub4 boolean; pub5 boolean; begin
  select count(*) into n from pg_proc where proname = 'fn_staff_set_company_tax' and pronamespace = 'public'::regnamespace;
  anon4 := has_function_privilege('anon', 'public.fn_staff_set_company_tax(uuid, text, jsonb, int)', 'execute');
  auth4 := has_function_privilege('authenticated', 'public.fn_staff_set_company_tax(uuid, text, jsonb, int)', 'execute');
  anon5 := has_function_privilege('anon', 'public.fn_staff_set_company_tax(uuid, text, jsonb, text, int)', 'execute');
  auth5 := has_function_privilege('authenticated', 'public.fn_staff_set_company_tax(uuid, text, jsonb, text, int)', 'execute');
  select exists (select 1 from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) x where p.oid = 'public.fn_staff_set_company_tax(uuid, text, jsonb, int)'::regprocedure and x.grantee = 0) into pub4;
  select exists (select 1 from pg_proc p, aclexplode(coalesce(p.proacl, acldefault('f', p.proowner))) x where p.oid = 'public.fn_staff_set_company_tax(uuid, text, jsonb, text, int)'::regprocedure and x.grantee = 0) into pub5;
  perform t_record('CT12 exactly the 4-argument and 5-argument forms exist; authenticated may execute both; anon and PUBLIC may execute neither',
    n = 2 and auth4 and auth5 and not anon4 and not anon5 and not pub4 and not pub5,
    format('n=%s auth4=%s auth5=%s anon4=%s anon5=%s pub4=%s pub5=%s', n, auth4, auth5, anon4, anon5, pub4, pub5));
exception when others then perform t_record('CT96 grant checks unexpected error', false, sqlerrm); end $$;

-- 0143: a role that does not see money reads none of the company tax fields; the owner reads them
select t_login('a0000000-0000-0000-0000-000000000003', 'hk@test.local');
set role authenticated;
do $$ declare d jsonb; begin
  d := fn_reservation_detail(t_id('res'))->'reservation';
  perform t_record('CT05 housekeeping reads neither the company tax fields nor the money fields of the same stay',
    not (d ? 'company_vat_number') and not (d ? 'company_address') and not (d ? 'company_po_box') and not (d ? 'company_name') and not (d ? 'total_halalas'), d::text);
  perform t_record('CT06 housekeeping cannot write the company tax either',
    t_fails(format('select fn_staff_set_company_tax(%L, %L, null, null, null)', t_id('res'), '300000000000003'), 'FORBIDDEN%') = 'ok', null);
exception when others then perform t_record('CT92 mask checks unexpected error', false, sqlerrm); end $$;
reset role;

select t_login('a0000000-0000-0000-0000-000000000001', 'owner@test.local');
set role authenticated;
do $$ declare d jsonb; begin
  d := fn_reservation_detail(t_id('res'))->'reservation';
  perform t_record('CT07 the owner still reads the company tax fields after the masked read',
    d ? 'company_vat_number' and d ? 'company_address' and d ? 'company_po_box' and d->>'company_vat_number' = '300000000000003', null);
exception when others then perform t_record('CT93 owner re-read unexpected error', false, sqlerrm); end $$;
reset role;

select case when ok then 'PASS' else 'FAIL' end as result, name, left(coalesce(detail,''),160) as detail from test_results order by name;
rollback;
