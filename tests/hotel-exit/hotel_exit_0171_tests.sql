-- =====================================================================
-- 0171 background hotel-exit restore: archives over the 5,000-row interactive
-- ceiling enqueue a job instead of failing the statement; the worker restores
-- in committed ticks. Proves on one database: enqueue + singleton, status and
-- cancel authorization, cancel only while pending, multi-tick resume, exact
-- counts, tombstone lifted last, audit chain. Synthetic hotel only
-- (171...0a exits; its ids never collide with other suites).
-- NOTE: no outer transaction -- p_hotel_exit_restore_worker does its own
-- COMMITs and can only run at top level. Assertions collect into x171 and a
-- final block raises unless every one passed. Bulk fixture insert runs with
-- triggers disabled on guest_profiles only (same declared deviation as the
-- exit fixtures; the row shape is written directly).
-- =====================================================================
\set ON_ERROR_STOP on

create table if not exists public.x171(name text, ok boolean, detail text);
delete from public.x171;
create or replace function public.x171_record(p_name text, p_ok boolean, p_detail text default null) returns void
language sql as $$ insert into public.x171 values (p_name, p_ok, p_detail) $$;
create or replace function public.x171_login(p_uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', coalesce(p_uid::text, ''), false);
  perform set_config('request.jwt.claims', case when p_uid is null then '{}' else json_build_object('sub', p_uid)::text end, false);
end $$;

-- ---------------------------------------------------------------- fixtures
insert into organizations(id, name_ar, guest_slug) values
  ('17100000-0000-0000-0000-00000000000a', 'فندق خلفية ١٧١', 'hotel-bg-171a');
insert into branches(id, organization_id, name_ar) values
  ('17100000-0000-0000-0000-0000000000a1', '17100000-0000-0000-0000-00000000000a', 'فرع ١٧١');
insert into auth.users(id, email) values
  ('17100000-0000-0000-0000-00000000000e', 'x171-owner@test.local'),
  ('17100000-0000-0000-0000-00000000000c', 'x171-stranger@test.local');
insert into staff_profiles(id, auth_user_id, organization_id, full_name, email, role) values
  ('17100000-0000-0000-0000-0000000000aa', '17100000-0000-0000-0000-00000000000e', '17100000-0000-0000-0000-00000000000a', 'مالك ١٧١', 'x171-owner@test.local', 'owner');
insert into branch_memberships(staff_id, branch_id) values
  ('17100000-0000-0000-0000-0000000000aa', '17100000-0000-0000-0000-0000000000a1');
insert into auth.sessions(id, user_id, not_after) values
  ('17100000-0000-0000-0000-0000000000b1', '17100000-0000-0000-0000-00000000000e', now() + interval '2 hours');
-- a live WhatsApp channel: the webhook's writes hang off fn_whatsapp_channel, which only returns
-- channels of platform_status='active' hotels (reviewer round-5 item 1)
insert into branch_whatsapp_channels(branch_id, organization_id, phone_number_id, status, mode) values
  ('17100000-0000-0000-0000-0000000000a1', '17100000-0000-0000-0000-00000000000a', '171000000000171', 'active', 'cloud_api');

alter table public.guest_profiles disable trigger all;
insert into guest_profiles(id, organization_id, full_name, phone)
 select gen_random_uuid(), '17100000-0000-0000-0000-00000000000a', 'نزيل ١٧١ ' || i, '056' || lpad(i::text, 7, '0')
   from generate_series(1, 5100) i;
alter table public.guest_profiles enable trigger all;

-- ---------------------------------------------------------------- exit the hotel (export, suspend, delete) as the owner
begin;
select public.x171_login('17100000-0000-0000-0000-00000000000e');
set local role authenticated;
select fn_hotel_exit_export('17100000-0000-0000-0000-00000000000a');
select fn_hotel_exit_suspend('17100000-0000-0000-0000-00000000000a');
select fn_hotel_exit_delete('17100000-0000-0000-0000-00000000000a', 'فندق خلفية ١٧١', '17100000-0000-0000-0000-00000000000a');
commit;

create temp table x171_job(id uuid, archive uuid);

-- T1: over-ceiling archive enqueues a background job
do $$ declare r jsonb; ok boolean;
begin
  perform public.x171_login('17100000-0000-0000-0000-00000000000e');
  r := (select fn_hotel_exit_restore('17100000-0000-0000-0000-00000000000a', a.id, '17100000-0000-0000-0000-00000000000a')
         from hotel_exit_archives a where a.organization_id = '17100000-0000-0000-0000-00000000000a');
  ok := coalesce((r->>'background')::boolean, false) and (r->>'job_id') is not null;
  perform public.x171_record('B1 over-ceiling restore returns background:true with a job id', ok, r::text);
  insert into x171_job select (r->>'job_id')::uuid, (r->>'archive_id')::uuid where ok;
exception when others then
  perform public.x171_record('B1 over-ceiling restore returns background:true with a job id', false, SQLERRM);
end $$;

-- T2: singleton -- a second restore attempt for the same hotel is refused
do $$ declare v_archive uuid; v_msg text; v_err text; ok boolean;
begin
  select archive into v_archive from x171_job limit 1;
  perform public.x171_login('17100000-0000-0000-0000-00000000000e');
  begin
    perform fn_hotel_exit_restore('17100000-0000-0000-0000-00000000000a', v_archive, '17100000-0000-0000-0000-00000000000a');
    v_msg := 'no error';
  exception when others then v_err := SQLERRM; end;
  perform public.x171_record('B2 second restore attempt refused EXIT: restore_in_progress', v_err = 'EXIT: restore_in_progress', coalesce(v_err, v_msg));
end $$;

-- T3: a stranger may not read job status
do $$ declare v_job uuid; v_err text;
begin
  select id into v_job from x171_job limit 1;
  perform public.x171_login('17100000-0000-0000-0000-00000000000c');
  begin perform fn_hotel_exit_restore_status(v_job); v_err := null;
  exception when others then v_err := SQLERRM; end;
  perform public.x171_record('B3 stranger status refused FORBIDDEN', v_err = 'FORBIDDEN: hotel owner required', coalesce(v_err, 'no error'));
end $$;

-- T4: the owner reads job status and sees the failures counter
do $$ declare v_job uuid; r jsonb;
begin
  select id into v_job from x171_job limit 1;
  perform public.x171_login('17100000-0000-0000-0000-00000000000e');
  r := fn_hotel_exit_restore_status(v_job);
  perform public.x171_record('B4 owner reads status (pending, failures counter present)',
    r->>'status' = 'pending' and (r ? 'failures'), r::text);
end $$;

-- T5: a zero-budget tick copies exactly one chunk and stops mid-copy, committed
call public.p_hotel_exit_restore_worker(0, 500);
do $$ declare j public.hotel_exit_restore_jobs%rowtype;
begin
  select * into j from public.hotel_exit_restore_jobs;
  perform public.x171_record('B5 short tick commits mid-copy (running, copy, 0 < rows_done < rows_total)',
    j.status = 'running' and j.phase = 'copy' and j.rows_done > 0 and j.rows_done < j.rows_total,
    j.status || '/' || j.phase || ' ' || j.rows_done || '/' || j.rows_total);
end $$;

-- T5b: mid-copy the hotel is suspended (round-4 2c) and its WhatsApp channel is invisible (round-5 item 1)
do $$ declare v_status text; v_reason text; v_ch jsonb;
begin
  select platform_status, platform_status_reason into v_status, v_reason
    from organizations where id = '17100000-0000-0000-0000-00000000000a';
  perform public.x171_record('B5b mid-copy platform_status suspended with in-progress reason',
    v_status = 'suspended' and v_reason = 'hotel exit (2.12): background restore in progress',
    v_status || ' / ' || coalesce(v_reason, 'NULL'));
  v_ch := fn_whatsapp_channel(p_phone_number_id => '171000000000171');
  perform public.x171_record('B5c mid-copy fn_whatsapp_channel returns NULL (webhook writes impossible)',
    v_ch is null, coalesce(v_ch::text, 'NULL'));
end $$;

-- T6: cancel while running is too late (conditional update, not read-then-write)
do $$ declare v_job uuid; v_err text;
begin
  select id into v_job from x171_job limit 1;
  perform public.x171_login('17100000-0000-0000-0000-00000000000e');
  begin perform fn_hotel_exit_restore_cancel(v_job); v_err := null;
  exception when others then v_err := SQLERRM; end;
  perform public.x171_record('B6 cancel while running refused EXIT: cancel_too_late', v_err = 'EXIT: cancel_too_late', coalesce(v_err, 'no error'));
end $$;

-- T7: the long tick finishes the restore
call public.p_hotel_exit_restore_worker(60, 5000);
do $$ declare j public.hotel_exit_restore_jobs%rowtype; n bigint; v_exit timestamptz; v_archive text; k int;
begin
  select * into j from public.hotel_exit_restore_jobs;
  perform public.x171_record('B7 long tick completes the job (done, all rows, failures reset)',
    j.status = 'done' and j.rows_done = j.rows_total and j.failures = 0,
    j.status || ' ' || j.rows_done || '/' || j.rows_total || ' failures=' || j.failures);
  select count(*) into n from guest_profiles where organization_id = '17100000-0000-0000-0000-00000000000a';
  perform public.x171_record('B8 exact row count restored (5100 guest_profiles)', n = 5100, n::text);
  select exited_at, exit_archive_id::text into v_exit, v_archive from organizations where id = '17100000-0000-0000-0000-00000000000a';
  perform public.x171_record('B9 tombstone lifted only at the end', v_exit is null and v_archive is null);
  select count(*) into k from platform_events
   where organization_id = '17100000-0000-0000-0000-00000000000a'
     and action in ('hotel.exit_restore_enqueued', 'hotel.exit_restored');
  perform public.x171_record('B10 audit chain carries enqueue + restored', k = 2, k::text);
  select platform_status::text into v_archive from organizations where id = '17100000-0000-0000-0000-00000000000a';
  perform public.x171_record('B10b post-restore platform_status back to the archived value', v_archive = 'active', v_archive);
  perform public.x171_record('B10c post-restore fn_whatsapp_channel returns the channel again',
    fn_whatsapp_channel(p_phone_number_id => '171000000000171') is not null, 'found');
end $$;

-- ---------------------------------------------------------------- round-5: a permanently failed job gets an honest reason
-- second exit cycle of the same hotel, then corrupt one archived row so the finalize hash check
-- fails on every tick after the copy completes (a tick that copies rows resets the counter; only
-- the repeated finalize failures accumulate it)
do $$ declare a public.hotel_exit_archives%rowtype;
begin
  perform public.x171_login('17100000-0000-0000-0000-00000000000e');
  perform fn_hotel_exit_export('17100000-0000-0000-0000-00000000000a');
  perform fn_hotel_exit_suspend('17100000-0000-0000-0000-00000000000a');
  perform fn_hotel_exit_delete('17100000-0000-0000-0000-00000000000a', 'فندق خلفية ١٧١', '17100000-0000-0000-0000-00000000000a');
  select * into a from public.hotel_exit_archives
   where organization_id = '17100000-0000-0000-0000-00000000000a' and status = 'deleted'
   order by requested_at desc limit 1;
  perform public.x171_login('17100000-0000-0000-0000-00000000000e');
  perform fn_hotel_exit_restore('17100000-0000-0000-0000-00000000000a', a.id, '17100000-0000-0000-0000-00000000000a');
  insert into x171_job(id, archive) select id, archive_id from public.hotel_exit_restore_jobs where status = 'pending';
end $$;

-- tick 1: registry + first chunk commit, so the in-progress reason is durably on the org row
call public.p_hotel_exit_restore_worker(0, 5000);
-- then the archive becomes unrestorable between ticks (operator error, concurrent change). Every
-- later tick raises EXIT: archive ... not restorable before any committed progress, so the
-- consecutive-failure counter accumulates: 10 ticks -> failed
update public.hotel_exit_archives set status = 'completed'
 where id = (select archive from x171_job order by ctid desc limit 1);

-- every tick now fails at the archive check with no committed progress; 10 consecutive -> failed
call public.p_hotel_exit_restore_worker(0, 5000);
call public.p_hotel_exit_restore_worker(0, 5000);
call public.p_hotel_exit_restore_worker(0, 5000);
call public.p_hotel_exit_restore_worker(0, 5000);
call public.p_hotel_exit_restore_worker(0, 5000);
call public.p_hotel_exit_restore_worker(0, 5000);
call public.p_hotel_exit_restore_worker(0, 5000);
call public.p_hotel_exit_restore_worker(0, 5000);
call public.p_hotel_exit_restore_worker(0, 5000);
call public.p_hotel_exit_restore_worker(0, 5000);
call public.p_hotel_exit_restore_worker(0, 5000);
call public.p_hotel_exit_restore_worker(0, 5000);
call public.p_hotel_exit_restore_worker(0, 5000);
do $$ declare j public.hotel_exit_restore_jobs%rowtype; v_status text; v_reason text; v_job uuid;
begin
  select id into v_job from public.hotel_exit_restore_jobs where status = 'failed' limit 1;
  select * into j from public.hotel_exit_restore_jobs where id = v_job;
  perform public.x171_record('B11 corrupted archive fails permanently after 10 consecutive failed ticks',
    j.status = 'failed' and j.failures >= 10, j.status || ' failures=' || j.failures || ' err=' || coalesce(j.error, 'NULL'));
  select platform_status, platform_status_reason into v_status, v_reason
    from organizations where id = '17100000-0000-0000-0000-00000000000a';
  perform public.x171_record('B12 failed job gets an honest reason, hotel stays suspended',
    v_status = 'suspended' and v_reason = 'hotel exit (2.12): background restore failed; the hotel stays suspended, contact support',
    v_status || ' / ' || coalesce(v_reason, 'NULL'));
end $$;

-- the operator remedies the archive, then a retry re-queues the job
update public.hotel_exit_archives set status = 'deleted'
 where id = (select archive from x171_job order by ctid desc limit 1);
do $$ declare v_job uuid; r jsonb; v_err text;
begin
  select id into v_job from public.hotel_exit_restore_jobs where status = 'failed' limit 1;
  perform public.x171_login('17100000-0000-0000-0000-00000000000e');
  begin r := fn_hotel_exit_restore_retry(v_job); v_err := null;
  exception when others then v_err := SQLERRM; r := null; end;
  perform public.x171_record('B13 retry re-queues the failed job', v_err is null and coalesce((r->>'ok')::boolean, false), coalesce(r::text, v_err));
end $$;
call public.p_hotel_exit_restore_worker(0, 5000);
do $$ declare v_reason text;
begin
  select platform_status_reason into v_reason from organizations where id = '17100000-0000-0000-0000-00000000000a';
  perform public.x171_record('B14 retry tick announces in-progress again',
    v_reason = 'hotel exit (2.12): background restore in progress', coalesce(v_reason, 'NULL'));
end $$;

-- Finish the retried synthetic job so the next suite can exercise the global singleton.
call public.p_hotel_exit_restore_worker(60, 5000);
do $$
begin
  perform public.x171_record('B15 retry completes and releases the active-job singleton',
    not exists (select 1 from public.hotel_exit_restore_jobs where status in ('pending','running'))
    and exists (select 1 from public.hotel_exit_restore_jobs where organization_id = '17100000-0000-0000-0000-00000000000a' and status = 'done'));
end $$;

-- ---------------------------------------------------------------- verdict
select case when ok then 'PASS' else 'FAIL' end || '|' || name || coalesce('  [' || detail || ']', '') from public.x171 order by ctid;
do $$
begin
  if exists (select 1 from public.x171 where not ok) then
    raise exception 'HOTEL EXIT 0171 TESTS FAILED';
  end if;
end $$;
