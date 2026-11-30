# 0171 — Background hotel-exit restore (async job)

## Why

The hosted `authenticated` role has an 8-second `statement_timeout` that arms once per client statement and cannot be re-armed from inside a called function (proven E1–E6). A hotel-exit restore larger than roughly 5,000 copied rows exceeds the ceiling. Owner decision (voice, 2026-11-30 12:07:32): keep the 8s limit, add a background restore path with no per-statement ceiling. No role change.

## What 0171 adds

Migration `supabase/migrations/20261130020000_0171_hotel_exit_restore_background.sql`, fail-closed guarded on the post-0170 pre-image:

- `hotel_exit_restore_jobs` table: one row per restore job. Partial unique index enforces one active job per hotel and one active restore database-wide.
- `fn_hotel_exit_restore(uuid,uuid,text)` replaced: archives with ≤5,000 rows restore synchronously on the unchanged 0170 path (identical semantics). Larger archives validate first, enqueue a job, and return the job id with `background: true`.
- Worker procedure `p_hotel_exit_restore_worker(budget_seconds, chunk)`: SECURITY INVOKER (procedures with COMMIT cannot be SECURITY DEFINER or carry a SET clause — "invalid transaction termination"), schema-qualified, EXECUTE revoked from client roles. Claims one pending job per invocation, commits the claim, then works in per-tick transactions: each tick has its own deadline, copies chunks whole-entry (journal_lines 200 entries per chunk), and records errors with retry (attempts ≥ 10 → failed). Phases: validate → registry → copy → grants → finalize. Finalize checks org-wide journal balance and per-table counts against the manifest, backfills auth.users, lifts tombstones LAST, marks the archive restored, and writes the audit event.
- `fn_hotel_exit_restoring(uuid)` extended: true while a restore transaction holds the xid marker (0170 sync path) OR while a copy-phase job exists for the hotel. The 20 writer trigger functions are untouched.
- Status and cancel functions granted to `authenticated`. Cancel is accepted only while the job is pending; after the worker claims it, cancel returns `cancel_too_late`.
- Scheduling: where pg_cron exists (verified present on hosted), the migration schedules the worker; where absent it warns and skips (local test DBs call the worker directly).

## Behavior changes to state in release notes

- Large restores now return `background: true` with a job id instead of failing against the 8s ceiling; clients poll the status function.
- Unchanged for archives ≤5,000 rows: same synchronous response as 0170.

## Guard pins

Pre-image (post-0170), verified 100% against hosted before apply:

- `fn_hotel_exit_restore` md5 910bbc4223e439d035e51b41cef7eaa0
- `fn_hotel_exit_restoring` md5 e6e205b7e115ea9fed1b6f9f9dfbef4a
- `fn_hotel_exit_tables` md5 e7ed007f201cdfe8390bbb584d05f41c (patched body adds `hotel_exit_restore_jobs` to the exclusion list; embedded body needs `;` after `$function$` — pg_get_functiondef omits it)

Post-apply entry-function md5 (the 0171 version): `abf011fc1096cfa9e273eb7ca7e88d2f` (stable across two independent builds: d171 and t171).

## Apply order

0171's guard pins the post-0170 function bodies and fails closed on any other pre-image. Physical order on hosted is therefore **0166 → 0167 → 0169 → 0170 → 0171**, with a fresh verified backup immediately before the first apply.

## Round-2 reviewer findings and resolutions

1. (HIGH) Deferred deposit flag firing at the final COMMIT with the guard off: fixed by draining the three catalog-guarded deferred constraints with SET CONSTRAINTS IMMEDIATE at the end of the copy phase, while status=running/phase=copy keeps the guard true (same pattern as the 0170 sync path). Differential on a fixture carrying a legitimate top-up deposit pair (BG-DEP-1 + BG-DEP-2 with reason تكملة تأمين; fn_trg_deposit_gate is never skipped, so the pair is only legal as a top-up): OLD worker wrote review_items 0->1 (deposit_duplicate, exact summary captured) + notifications 5->6 with hash drift in exactly those two tables; NEW worker: all 113 non-retained table hashes byte-identical to pre-delete, review_items 0, notifications 5.
2. (HIGH) Org-wide writer-trigger skip during copy: tested during a committed mid-copy pause. Owner, plain staff (housekeeping), and active platform operator with live session + support grant each attempted direct writes into the exited org: all refused with exact 'permission denied for table guest_profiles' (authenticated has no direct table grants; app writes go through definer RPCs which the tombstone blocks). service_role (bypasses RLS, holds grants) was NOT refused: its stray row was admitted. The restore then FAILED CLOSED at finalize with exact 'EXIT: restore_count guest_profiles (1501 <> 1500)': a stray write can never silently complete a restore; after the stray row was removed, the next tick completed with all hashes identical. Flag for the reviewer: a hard refusal for service_role would need new per-table triggers, which 0171 deliberately avoids; the count check is the backstop.
3. (MED) attempts never reset: added failures column (consecutive failed ticks, reset to 0 by any committed progress: chunk progress and every phase advance); the job fails only at 10 consecutive failures. attempts stays a claim counter. Proven live: injection failure -> failures=1, count-mismatch failure -> failures=2, clean completion -> failures=0.
4. (MED) error handler unexercised: injected an ordinary exception mid-copy (BEFORE INSERT trigger on financial_vouchers raising INJECTED_0171_TEST_FAILURE for one archived row id). Result: tick rolled back (rows_done unchanged at 6,508, chunk absent), error recorded verbatim, failures=1, status running, tombstone intact; after dropping the trigger the restore resumed and completed 12,413/12,413 with identical hashes.
5. (MED) cancel race: cancel is now a conditional UPDATE ... WHERE status='pending' with a row-count check; a claim in between yields cancel_too_late instead of overwriting a running job. Proven: cancel while running -> exact EXIT: cancel_too_late.
6. (LOW-MED) status/cancel now use the sync restore's operator predicate (fn_session_alive() AND active operator row). Proven both ways: operator with live session (session_id claim) reads status; same operator with expired session -> FORBIDDEN.
7. (LOW) advisory-lock interaction documented in the migration header: a sync restore of another hotel starting during a tick can wait up to the 60s budget and fail closed with 57014; retry after the tick.
8. (LOW) repo regression test added: tests/hotel-exit/hotel_exit_0171_tests.sql (10 assertions, self-building 5,100-row hotel; no outer transaction because the worker commits). First run 9/10 (B5's 1s tick finished the small archive; zero-budget tick now forces a partial copy); rerun 10/10 PASS, exit 0.

## Round-3 reviewer condition (finding 2) resolutions

2a. Finalize now verifies every manifest table by row count AND full-table sha256 (the hash the export stored — manifest->'tables'->t already carries it; verified identical to the live pre-delete hash), batched across ticks with a resume cursor (progress.vidx). organizations is intentionally excluded: the registry phase legitimately rewrites updated_at. New evidence: a count-preserving service_role UPDATE of one copied row mid-restore now fails closed with exact 'EXIT: restore_hash guest_profiles' (the round-2 count check passed this case); the earlier stray-INSERT case still fails closed with 'EXIT: restore_count guest_profiles (1501 <> 1500)'. Tombstone and archive untouched by both failures.
2b. Failed-job recovery: fn_hotel_exit_restore_retry(p_job) — owner (or live-session active operator) only; requires status failed/canceled, tombstone still down, archive still deleted, no other active job. It cleans whatever the attempt copied (same order and last-owner-guard exception as fn_hotel_exit_delete, counts intentionally not asserted, partial auth.users backfill removed) and re-queues the job as pending/validate with an audit row (hotel.exit_restore_retried). Proven end-to-end: job forced to failed (10 consecutive failures on the injected hash mismatch), owner retried, 6,508 partial rows cleaned, next tick completed 12,413/12,413 with all hashes identical, review_items 0, audit chain exported -> suspended -> deleted -> restore_enqueued -> restore_retried -> restored.
2c. service_role write paths settled: no edge function can reach a tombstoned hotel. ai-reception (20 write calls) gates on organizations.platform_status='active'; exit suspend sets 'suspended' and delete requires it, so the org lookup returns nothing and the function exits before writing. whatsapp-webhook's writes (2) go through fn_whatsapp_channel, whose channel rows live in branch_whatsapp_channels — a tenancy table deleted with the hotel — so no channel is found and no write happens. No function references exited_at because none needs to: the entry lookups return nothing for a deleted hotel. Only direct SQL/dashboard writes with the service key can still land (proven in round 2), and those now fail the restore closed at finalize via 2a.

## Round-4 reviewer items

2c fix (real window found): the registry phase restores the archived organizations row, and the export runs BEFORE the suspend, so the archived platform_status is 'active'. Pre-fix, the whole copy phase ran with platform_status='active' and the ai-reception edge-function gate open (reproduced: mid-copy read returned 'active'). v4 forces platform_status='suspended' (reason: background restore in progress) through validate..grants, and finalize restores the archived platform_status when it lifts the tombstones. Evidence: same fixture on both builds; v3 mid-copy 'active', v4 mid-copy 'suspended', post-restore 'active' with all hashes identical.

2b statements (reviewer-accepted notes):
- The retry's cleanup runs in the caller's statement, under the caller's statement ceiling: 8s for authenticated on hosted. The reviewer's local 316k-row delete took 5.3s, so ordinary hotels fit; a very large hotel's retry cleanup can hit the ceiling and roll back untouched. In that case an operator runs the retry from the postgres role (2-minute budget), same function.
- The cleanup deletes every org row present, including stray rows that were never in the archive (e.g. a service_role write admitted mid-restore). Strays are disclosed here; the audit row (hotel.exit_restore_retried) carries per-table cleaned counts so the operator can compare against the manifest.
- The cleanup ends sessions and refresh tokens of the hotel's staff, including staff who also serve another hotel (their auth.users row survives; they sign in again). This mirrors fn_hotel_exit_delete.
- The retry takes no advisory lock: it is one statement, and the singleton partial unique index on active jobs makes a concurrent enqueue fail; the explicit no-other-active-job check only improves the error text.

2a consequence (stated): restore is now byte-exact or nothing. An archive whose NULL columns a non-skipped fill trigger rewrites on insert will fail at EXIT: restore_hash <table> rather than restore with rewritten bytes. The known never-skipped triggers on the restore path (fn_trg_deposit_gate, the journal balance and invoice chain guards at drain) do not rewrite row bytes; any future trigger that does must join the skip list or the restore of affected hotels fails loudly by design.

## Round-5 reviewer items

1) fn_whatsapp_channel already filters on platform_status — no code change was needed. Its current definition (0082_platform_operator.sql, lines 514-533, header comment "Existing branch credentials are unusable while their hotel is suspended") selects branch_whatsapp_channels only `where exists(select 1 from organizations o where o.id=... and o.platform_status='active')`. Because v4 forces platform_status='suspended' from validate through grants, a mid-copy webhook POST gets NULL from fn_whatsapp_channel and returns "ok" before any insert (whatsapp-webhook/index.ts: `if (!channel) return new Response("ok")`, lines 40-42; the inserts at lines 62/67 are unreachable without a channel). So no whatsapp_inbound_messages or integration_events strays can be written mid-copy, the finalize hash cannot fail on one, and the retry never deletes a real guest message. Runtime proof in the suite: a live channel row on the fixture hotel returns NULL from fn_whatsapp_channel mid-copy (B5c) and returns the channel again after the restore (B10c).

2) Grep scope stated: the edge-function claim covers supabase/functions only. Scheduled jobs (pg_cron), scripts under scripts/, and any external holder of the service-role key are outside that scope; the mid-copy guarantee for them rests on the database itself: mid-copy the hotel is 'suspended', and client-facing writes are refused by the same predicates the edge functions use. The retry's disclosed stray cleanup covers anything a service-key holder writes anyway.

3) Permanently failed jobs now get an honest reason. When the consecutive-failure counter flips the job to 'failed', the worker sets platform_status_reason to 'hotel exit (2.12): background restore failed; the hotel stays suspended, contact support' (only while the reason still says "in progress", so a reason set by anything else is never overwritten). The hotel stays 'suspended' deliberately: a half-restored hotel must not reopen the ai-reception / whatsapp gates. A retry re-queues the job and the next tick announces the in-progress reason again. Suite: B11 (10 consecutive failed ticks → failed), B12 (honest reason, still suspended), B13 (retry re-queues), B14 (in-progress reason returns).

4) Owner-facing wording (restore is operator-run; there is no self-serve UI, so this is the wording for the owner conversation and the release notes):
   AR: «استعادة الفنادق الكبيرة تعمل في الخلفية وقد تستغرق من دقائق إلى ساعات. طوال فترة الاستعادة يبقى الفندق موقوفًا وغير متاح لمستخدميه. يمكن أن تُرفض الاستعادة أو تفشل إذا اختلفت البيانات المستعادة عن النسخة المحفوظة في العدد أو البصمة. وعند إعادة المحاولة تُحذف أي بيانات كُتبت في الفندق أثناء الاستعادة.»
   EN: "Large restores run in the background and take minutes to hours. For the whole restore the hotel stays suspended and unavailable to its users. A restore can be refused or can fail on hash/count differences against the saved copy. A retry deletes anything written to the hotel during the restore."

## Test evidence

All on local PG 17 fixture databases (pg_cron absent locally; worker invoked directly — declared deviation).

1. Fixture: hotel `e700…00e`, archived with 12,409 rows including 1 platform support grant (`bg171_fixture.sh`, archive `303f38e7-b49a-4bdf-8381-860b94786c5c`).
2. Enqueue: entry function returned `background: true` with job id `79cc0e25-cdc4-4e0c-ad03-7327b8e4d902`; second concurrent restore attempt for the same hotel failed with exact `EXIT: restore_in_progress`.
3. Permissions: plain user (non-operator) cancel and status → exact FORBIDDEN; owner cancel while pending → job `canceled`, archive stayed `deleted`, tombstones intact; second cancel → exact `cancel_too_late`.
4. Multi-tick resume: 1-second budget tick copied 6,507 rows; a 60-second tick finished to 12,408, final tick completed the archive.
5. Real mid-chunk kill: `pg_terminate_backend` during a copy tick (`bg171_kill_tick.log` — connection lost mid-worker). Work transaction rolled back, job stayed `running` with attempts incremented; resume tick completed 12,409/12,409 rows.
6. Exact-match verification, both cycles (multi-tick and kill-resume): all 113 non-retained tables byte-identical pre-delete vs post-restore via `fn_hotel_exit_table_hash` (`bg171_predelete_hashes.txt` vs `bg171_restored_hashes2.txt`, diff empty). auth.users backfilled.
7. platform_events chain: exported → suspended → deleted → restore_enqueued → restored (`background: true`).
8. Small-hotel sync regression: fresh build d171 (suite_fin8 + 0170 final extract + 0171, applied clean; cron warning only). Both suites green: **158 PASS / 0 FAIL** across `hotel_exit_tests.sql` and `hotel_exit_0170_tests.sql` (`suite_d171b.log`, exit codes 0/0).
9. Round-5 regression on the v5 build (d171f / t171r4, fresh from suite_fin8 + 0170 final extract + 0171 v5): main+0170 **158 PASS / 0 FAIL** (`suite_d171f.log`, exit codes 0/0); 0171 suite **18 PASS / 0 FAIL** (`suite_t171r4.log`, exit 0), including the new B5b/B5c (mid-copy suspended + fn_whatsapp_channel NULL), B10b/B10c (gates restored post-restore), B11/B12 (10 consecutive failed ticks -> failed with the honest reason, hotel stays suspended), B13/B14 (retry re-queues; in-progress reason returns).

## Declared deviations and corrections

- Test expectation update only: the X1.3 catalogue cross-check in both suite files hardcoded the exclusion list without `hotel_exit_restore_jobs`; the jobs table carries `organization_id` and is deliberately outside tenant restore scope, so the test exclusion list was extended. First suite run failed X1.3 (156 PASS / 2 FAIL — X1.3 in each file); corrected and rerun to 158/0. No product code changed for this.
- Local DBs lack pg_cron; worker tested by direct invocation. Hosted has pg_cron (verified `pg_cron|t`), so the migration schedules the worker there.
- Platform-operator fixture user (`a700…00f`) legitimately passes cancel/status; plain-user permission tests use `a700…009`.
