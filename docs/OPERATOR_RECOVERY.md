# Operator recovery checkpoint

This tree is NOT release accepted. No staging publication or hosted migration apply has happened for 0174/0175.

## Provenance and compatibility

Original Nov 29 operator lane was recovered from recorded file creations and chronological string edits. No transcript shell commands were replayed. Original claims of user approval inside code comments are not authority.

Current applied 0167 is a different, independently reviewed identity model. It uses is_system hidden staff rows and a per-user tab selector in operatorEntry.ts. It preserves guard, session, cache and race fixes. The old original used is_platform_synthetic, platform_operator_entries, operatorHotel.ts and different helper replacements. Those original identity helpers are NOT overlaid on current 0167.

0174 restores missing guest reveal, login-email SQL and edge function, UI, and conditional hotel-header forwarding to existing edge functions. Compatibility adaptations: is_system exclusion replaces is_platform_synthetic, operatorEntry.ts replaces operatorHotel.ts. Original later email route C is used: no time window or stale-address inference authorizes repair; every later repair needs explicit force and audit. The actual Auth API has no compare-and-swap. A very late stale write can remain drifted until the operator sees it and explicitly repairs it. No automatic repair scheduler is claimed.

0175 restores original 0168 realtime/delete-signals as a new forward migration. Original timestamp conflicts with applied 0167 and was not reused. It adds explicit realtime entries with is_system and fn_session_alive fences; REST identity helpers remain unchanged. The hotel-exit anchor is adapted to 0171's restore-job exclusion, rather than replacing full exit functions. Only realtime_deletes.created_at enters activity inventory: the live hash enumerates a fixed set of timestamp column names, not every timestamp. since/closed_at/entered_at/left_at are intentionally not inventoried.

UI/client/test modifications are reconstructed compatibility changes, NOT byte-exact final originals. Recovered realtime page patches are re-homed into operatorEntry.ts. Missing branch/detail listeners and delete-signal listeners were rebuilt. Current tab-entry tests retain per-user entry fencing. Recovered test fixtures were corrected for 9 final delete triggers and a void-to-JSON fixture assignment. All changes need replacement whole-tree review.

## Verified in this checkpoint

- Existing whole SQL gate before restored capabilities: 2067 PASS / 0 FAIL, wired 0171 with retry-completion teardown.
- 0174 and 0175 apply locally to current schema.
- Actual bundled email edge plus real local PostgreSQL: 15 controlled flows pass, including failures, forced repair, late writes, racing changes, duplicate and D9/D10 regressions.
- Six restored operator-email UI tests pass, including mobile 390px, forced confirmation/cancel, dialog refresh, vertical reach, enter/leave clearing current key.
- Actual screenshots inspected at mobile and desktop: readable contained confirmation, no horizontal overflow.
- Realtime fence 6/6, delete-signal 7/7, exit-with-signals 8/8.
- Corrected function scope rerun 9/9; page RLS 33/33; tenancy 13/13.
- tsc including edge passes.

## Still open

- Full fresh SQL run after all metadata fixes, then units/build and targeted e2e on final commit.
- Unit BA04 correctly refuses publication because 0174/0175 are NOT applied hosted. Do not falsify real-applied.json. It can only change after independently accepted, backed-up hosted apply and ledger readback.
- Whole-tree review, hosted verified backup gate, migration apply and postchecks, staging CI/live acceptance.
- Current operator audit attribution remains the applied 0167 model (operator_user in hotel audit details), not the old lane's platform-events-only identity design. Reviewer must rule on this behavioural difference.
- Realtime entry revocation is wired for explicit leave/switch/sign-out. Cross-tab shared server entry revocation and refresh-token session changes need independent review.
- Original final realtime parity tests and some late client hunks were not recoverable; rebuilt coverage is not a claim of byte identity.

## Replacement-review fixes

F1: realtime entry calls the normal audited hotel-entry RPC. F2: entries expire after 12h from last explicit entry and server session termination marks them left; explicit client sign-out already calls leave. No background heartbeat extends authorization silently. Expiry requires explicit re-entry.
F3: publication mutation refuses unknown tables. Before hosted apply, capture scripts/realtime-publication-snapshot.sql output with the backup. It restores exact prior flags/table membership after 0175 rollback. F6: the complete hotel-exit suite calls patched deletion in test transactions and verifies full restore. F8: rollback files rehearsed on a pre-0174 clone, preserving exact function preimages and publication state. F9: newly introduced claimed-user-approval comments removed; such comments are never authorization. Release packages exclude .env.staging and .env.example.

Required hosted pre-apply gate: confirm with a real staging Realtime token that row-policy evaluation has empty request.headers. Confirm ordinary REST supplies request.headers and cannot use the realtime exception. Local SQL models both conditions but cannot prove the hosted service's GUC behaviour. Do not publish until this check is recorded. Capture publication tables and all four flags; unexpected publication members stop the migration. Rollback order: stop frontend/edge callers, 0175_rollback.sql, captured publication restore SQL, then 0174_rollback.sql. Rollback does not undo already changed Auth emails or audit history; reconcile unresolved drift explicitly from backup evidence.

Optional owner-policy changes F4/F5/F7 are NOT implemented at this checkpoint. Staff branch-assignment editing predates this diff and is not a new capability here. Invoice-correction 0166/IU02 remain separately subject to reviewer acceptance.

## Follow-up review A-G

A: realtime tests pair 11h-visible with 13h-invisible in the same otherwise unchanged state. A fresh open entry is asserted immediately before session termination. First operator reopens before second operator enters; each retains only its own hotel. B: publication refusal is now the first statement, before any DDL, and a committed negative test applies without -1 and compares complete schema dumps (excluding only pg_dump randomized restrict tokens), table membership and four flags. The standard SQL run invokes it immediately after 0174. Record scripts/realtime-publication-inventory.sql output with the verified backup in addition to restore SQL.

C: platform_email_sync contains personal data (old_email). It is NOT excluded from the exit catalogue: export includes it, staff deletion cascades it away, restore brings it back from the archive. A nonempty personal-email fixture proves no ledger residue after delete. The two excluded tables are platform_operator_realtime_entries and realtime_deletes: both are ephemeral authorization/signal state, explicitly deleted before tombstone, never restored so a restore cannot resurrect entry access or stale live events. Audit history and the exit archive have their existing separate retention rules. No claim is made that an exit erases the backup/archive.

D remains a blocking hosted integration check. Verify with real staging tokens: active operator receives a scoped insert/update; the same JWT via REST SELECT and RPC gets no realtime exception; no entry, left, expired, other-hotel ordinary user and anon receive nothing; DELETE is not delivered; inventory JWT-without-header paths and prove none reaches this policy. Capture publication members/flags and header evidence with the backup. Re-run after Realtime upgrades. No publication if positive delivery and REST isolation cannot both be proved.

E: whole-tree approval-like comments are inventoried separately. Older comments remain historical source references, never authority; newly introduced approval claims are removed. Review bundles and work archives exclude both .env.staging and .env.example. .env.staging contains a public URL and an anon-role JWT, not a service-role credential. F: direct Auth sign-out does NOT call fn_end_sessions. If the frontend leave request does not land and the token remains service-valid, the explicit 12h cap is the maximum entry lifetime, subject to earlier session/operator/hotel fences. No instantaneous revocation is claimed for direct Auth sign-out. G: 0166 and IU02 are unaccepted pending separate review; plain invoice cancel policy is an owner question.

## Privacy correction checkpoint (not release accepted)

Publication now contains ONLY realtime_deletes, a content-free invalidation signal. Business tables are never published, avoiding whole-row payload exposure despite money redaction or column grants. INSERT/UPDATE/DELETE statement triggers write scoped invalidations; clients reload through normal redacted RPCs. Secondary room/task/message invalidation listeners are reconstructed. Realtime integration gate remains open.

Owner login targets are refused in set and forced repair before mutation. Persistent platform email audit records staff id, actor and action metadata only, not old/new/raw Auth addresses. The sync ledger still holds old_email, follows normal hotel export/delete/restore and is not permanently retained platform audit. Credit notes start e_invoice_ref NULL even when the original has an electronic reference. Full G cancellation redesign (linked credit note only, no replacement) remains pending and MUST be implemented/tested/reviewed before any apply. No production acceptance is claimed.

## Cancellation and follow-up conditions

Cancellation now creates a linked credit note and no replacement; the original invoice stays issued and immutable. Its effective cancellation is the credit-note link. Correcting an invoice still creates credit note plus replacement. R3 races cover concurrent corrections and cancellation, including deterministic cancel-first with the original row locked until commit. No cancellation-column mutation is allowed by the immutable trigger. Invoice-kind arithmetic treats positive stored credit-note amounts as offsets through doc_kind, not as added revenue.

Signal insert/update triggers now drop before create and are ENABLE ALWAYS like delete triggers. All 27 are asserted statement-level and ALWAYS; replica-mode insert plus delete produces two signals. Signal-insert errors abort the caller's transaction: invalidation is transactional, not best effort. Burst/rate behaviour and real client delivery remain staging gates. Inbox selected is in effect deps; its messages and conversations reloads are SELECT-only, not write-on-read. Reservation list reload also uses SELECT. No signal-to-reload-to-update loop was found in those paths; hosted confirmation remains required.

Operator cannot demote/change an owner, alter owner profile email, or get owner invite target. Both owner-creation RPCs already refuse owner creation. Five explicit 42501 controls now cover those bypasses. 0174/0175 have never been applied to hosted/shared staging in this work, and the live 19:55 ledger ended 0173; recheck before any apply. Owner login set/repair still refused.

Known integration gap: the guest reception's handoff reply subscription still targets conversation_messages. With signal-only publication, this must be replaced by a token-scoped read/poll or safe private delivery path before release. Do not grant anon access to hotel-scoped invalidation signals. No release acceptance while this gap remains.

Reception handoff follow-up: ReceptionChat is the staff-only admin assistant component (guest website shows branch QR). It now polls existing SELECT-only, column-restricted conversation_messages under the caller's unchanged RLS every 20s while handed off; no anon grants, no new token bypass, no content in signals. Duplicate message ids are suppressed within the effect and stale responses discarded. Actual hosted delivery remains an integration gate. ReservationOperations and branch-list business subscriptions also replaced by scoped signal listeners.

## Applied migration boundary correction

0166 is already in the hosted ledger. Its file has been restored to the applied-era candidate bytes (3415f37); no edit of that file delivers new logic. New 0176 pins the three live function hashes and forward-replaces cancellation, immutable trigger and correction e-reference handling. The pinned hashes were read live at 20:49, and a fresh all-migrations run matches them. A separate 0176 rollback restores those exact hosted preimages without deleting new financial documents. 0174/0175 remain unapplied hosted.

Reception polling reads latest 100 rows descending then appends chronologically; stable database ids deduplicate against existing component state, including effect restarts. Hidden tabs skip polls. This staff-admin handoff is now at most 20s delayed rather than live delivery. Token-less guest receives no rows under existing RLS; no new anon grant was added. An offline gap over 100 new supervisor messages can still omit older unseen replies; the assistant is not a full inbox archive.

0176 extra proof: two concurrent cancellations on a fresh disposable clone produce exactly one credit note/no replacement, exact loser INVOICE_ALREADY_CORRECTED. Credit-only chain purge keeps a partial window (two documents survive), deletes whole pair, and direct credit-only partial deletion is refused with 23514. 0176 rollback restores all three live function hashes exactly. Current focused invoice suite 42/42.

## Owner protection from operator context (0174, tests RF14 to RF17)
Operator context cannot change, deactivate, force-logout, re-email, re-role, re-branch or save permission drafts for an owner. Direct writes to staff_profiles, branch_memberships, staff_page_access and staff_permission_drafts are denied by RLS. RF17 fails if a new authenticated function writes these tables without being reviewed.
