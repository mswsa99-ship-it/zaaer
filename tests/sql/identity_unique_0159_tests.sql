-- 0159: a typed phone is never a key (phones repeat); an identity number belongs to one guest profile per organization. Synthetic, rolled back.
begin;
\set ON_ERROR_STOP off
create temp table test_results(name text, ok boolean, detail text);
grant all on test_results to public;
create temp table ids(k text primary key, v uuid);
grant all on ids to public;
create or replace function t_login(p_uid uuid, p_email text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', p_uid::text, false);
  perform set_config('request.jwt.claims', json_build_object('sub', p_uid, 'email', p_email)::text, false);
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
create or replace function t_closing(p uuid) returns day_closings language sql security definer as $$ select * from day_closings where id = p $$;
create or replace function t_count(p_sql text) returns bigint language plpgsql security definer as $$ declare n bigint; begin execute p_sql into n; return n; end $$;
create or replace function t_today(p uuid) returns date language sql security definer as $$ select fn_branch_today(p) $$;
-- what a script could compute itself from what it reads: the md5 of the day's money (no review token)
create or replace function t_forge(p uuid) returns text language sql security definer as $$
  select fn_day_closing_summary_hash(fn_day_closing_compute(c.branch_id, c.business_date), fn_day_closing_lines_json(c.id)) from day_closings c where c.id = p $$;
select t_login('a0000000-0000-0000-0000-000000000001', 'owner@test.local');
set role authenticated;
do $$ declare r jsonb; bb uuid; catb uuid; bha uuid := '00000000-0000-0000-0000-000000000010'; catha uuid; x jsonb; y jsonb; begin
  r := fn_admin_upsert_branch('{"name_ar":"فرع الهوية","name_en":"Identity branch","tax_rate_bp":0}'); bb := (r->>'id')::uuid;
  r := fn_admin_upsert_room_category(jsonb_build_object('branch_id', bb, 'name_ar', 'غرفة الهوية', 'base_price_halalas', 20000)); catb := (r->>'id')::uuid;
  perform fn_admin_upsert_room(jsonb_build_object('branch_id', bb, 'category_id', catb, 'room_number', '901'));
  r := fn_admin_upsert_room_category(jsonb_build_object('branch_id', bha, 'name_ar', 'غرفة الهوية أ', 'base_price_halalas', 20000)); catha := (r->>'id')::uuid;
  perform fn_admin_upsert_room(jsonb_build_object('branch_id', bha, 'category_id', catha, 'room_number', '911'));
  perform fn_admin_upsert_room(jsonb_build_object('branch_id', bha, 'category_id', catha, 'room_number', '912'));
  x := fn_staff_create_reservation(jsonb_build_object('branch_id', bb, 'category_id', catb, 'check_in', (t_today(bb) + 20)::text, 'check_out', (t_today(bb) + 21)::text,
          'guest_phone', '0551000171', 'guest_name', 'ماجد الهوية', 'source_id', '00000000-0000-0000-0000-000000000021'));
  y := fn_staff_create_reservation(jsonb_build_object('branch_id', bha, 'category_id', catha, 'check_in', (t_today(bha) + 20)::text, 'check_out', (t_today(bha) + 21)::text,
          'guest_phone', '0551000171', 'guest_name', 'ناصر الهوية', 'source_id', '00000000-0000-0000-0000-000000000021'));
  insert into ids values ('bb', bb), ('catha', catha), ('p_other', (x->>'guest_profile_id')::uuid), ('p_own', (y->>'guest_profile_id')::uuid),
    ('res_own', (y->>'id')::uuid), ('res_other', (x->>'id')::uuid);
  perform t_record('ID01 the same phone on two bookings, two names: two separate profiles, nothing merged', (x->>'guest_profile_id') <> (y->>'guest_profile_id'), null);
exception when others then perform t_record('ID90 fixture', false, sqlerrm); end $$;
reset role;
-- identity: the other-branch profile already holds the number; the own-branch guest is then verified with the same number
update guest_profiles set identity_fingerprint = 'fp-id-0159', identity_type = 'national_id', identity_last4 = '0159' where id = t_id('p_other');
update reservation_guests set identity_fingerprint = 'fp-id-0159', identity_type = 'national_id', identity_number_last4 = '0159', verification_status = 'verified'
 where reservation_id = t_id('res_own') and is_primary;
select t_login('a0000000-0000-0000-0000-000000000002', 'sup@test.local');
do $$ declare g uuid; e text; d text; begin
  select id into g from reservation_guests where reservation_id = t_id('res_own') and is_primary;
  begin perform fn_link_guest_profile(g); e := 'accepted'; exception when others then get stacked diagnostics e = message_text, d = pg_exception_detail; end;
  perform t_record('ID02 a second profile cannot take an identity number another profile holds', e like 'DUPLICATE_IDENTITY_NUMBER%', e);
  perform t_record('ID03 the supervisor, who cannot see the holder (other branch), is not told its id', d is null or d = '', coalesce(d, 'null'));
  perform t_record('ID04 nothing was stamped on the refused profile', (select identity_fingerprint from guest_profiles where id = t_id('p_own')) is null, null);
end $$;
select t_login('a0000000-0000-0000-0000-000000000001', 'owner@test.local');
do $$ declare g uuid; e text; d text; begin
  select id into g from reservation_guests where reservation_id = t_id('res_own') and is_primary;
  begin perform fn_link_guest_profile(g); e := 'accepted'; exception when others then get stacked diagnostics e = message_text, d = pg_exception_detail; end;
  perform t_record('ID05 the owner, who sees every branch, is given the holder id to open', e like 'DUPLICATE_IDENTITY_NUMBER%' and d = t_id('p_other')::text, coalesce(d, 'null'));
  begin update guest_profiles set identity_fingerprint = 'fp-id-0159' where id = t_id('p_own'); e := 'accepted'; exception when unique_violation then e := 'unique'; end;
  perform t_record('ID06 the database itself refuses the same number on a second profile of the organization', e = 'unique', e);
  perform t_record('ID07 the unique index is per organization and ignores profiles without a number', exists (select 1 from pg_indexes where indexname = 'uniq_guest_profiles_identity' and indexdef like '%(organization_id, identity_fingerprint)%' and indexdef like '%identity_fingerprint IS NOT NULL%'), null);
  -- a guest with no profile and a verified number reuses the holder of that number (identity, never phone)
  update reservation_guests set guest_profile_id = null where reservation_id = t_id('res_own') and is_primary;
  perform fn_link_guest_profile(g);
  perform t_record('ID08 a verified number reuses the profile that holds it (identity-based, not phone-based)', (select guest_profile_id from reservation_guests where id = g) = t_id('p_other'), null);
end $$;
select case when ok then 'PASS' else 'FAIL' end as result, name, left(coalesce(detail,''),160) as detail from test_results order by name;
rollback;
