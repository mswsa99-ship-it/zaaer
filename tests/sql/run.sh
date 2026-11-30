#!/usr/bin/env bash
# Runs all migrations + security tests on a throwaway local Postgres database.
# Usage: PGHOST=... PGPORT=... PGUSER=postgres tests/sql/run.sh
set -euo pipefail
cd "$(dirname "$0")/../.."
DB="${TEST_DB:-airec_test}"
source "$(dirname "$0")/bootstrap.sh"
bootstrap_db "$DB"
# A test file fails the suite when psql printed an error or the file printed a FAIL row, not only when its own end
# check raised: a block that breaks records nothing, and a check that never ran must not pass for one that passed
# (23 Nov 2026: TN20 named a variable "both", a reserved word; its block failed and the suite still exited 0).
run_tests() {
  local out="${TMPDIR:-/tmp}/sql-tests-$$.log"
  psql -d "$DB" -f "$1" 2>&1 | tee "$out"
  if grep -qE '^psql:.*ERROR:' "$out" || grep -qE '^[[:space:]]*FAIL[[:space:]]*\|' "$out"; then
    echo "SQL TESTS FAILED: $1 printed an error or a FAIL row (above)"; rm -f "$out"; exit 1
  fi
  rm -f "$out"
}
for f in supabase/migrations/*.sql; do
  echo "== applying $f"
  psql -d "$DB" -v ON_ERROR_STOP=1 -q -f "$f" 2>&1 | awk '!/NOTICE/'
  if [[ "$(basename "$f")" == 20261130050000_0174* ]]; then bash tests/sql/realtime_publication_guard_0175.sh "$DB"; fi
done
echo "== running restored realtime capability suites"
run_tests tests/sql/operator_realtime_fence_0175_tests.sql
run_tests tests/sql/realtime_delete_signal_0168_tests.sql
run_tests tests/hotel-exit/hotel_exit_signals_0168_tests.sql
echo "== running platform tests (hosted-Supabase compatibility)"
run_tests tests/sql/platform_tests.sql
echo "== running security tests"
run_tests tests/sql/security_tests.sql
echo "== running core acceptance tests"
run_tests tests/sql/core_tests.sql
echo "== running knowledge-base tests"
run_tests tests/sql/knowledge_tests.sql
echo "== running policy/knowledge inheritance tests"
run_tests tests/sql/inheritance_0149_tests.sql
echo "== running reservation-parity tests"
run_tests tests/sql/parity_tests.sql
echo "== running external-review fix tests"
run_tests tests/sql/review_tests.sql
echo "== running AI settings tests"
run_tests tests/sql/ai_settings_tests.sql
echo "== running branch-local date tests"
run_tests tests/sql/local_date_tests.sql
echo "== running phone lookup tests"
run_tests tests/sql/phone_lookup_tests.sql
echo "== running WhatsApp Web bridge tests"
run_tests tests/sql/whatsapp_bridge_tests.sql
echo "== running key-box code tests («الرموز»)"
run_tests tests/sql/keybox_codes_tests.sql
echo "== running audit trace and mid-operation failure tests (G22, X08)"
run_tests tests/sql/audit_trace_tests.sql
run_tests tests/sql/audit_chain_tests.sql
echo "== running core money tests (methods, accounts, settlements, tax zero — Phase 1)"
run_tests tests/sql/money_core_tests.sql
echo "== running rates tests (0030: price calendar, weekly/monthly, nights, discount limits)"
run_tests tests/sql/rates_tests.sql
run_tests tests/sql/phase4_money_controls_tests.sql
run_tests tests/sql/opening_negative_cash_tests.sql
echo "== running stay cycle tests (0032–0033: arrival, Shomoos, night-by-night payment, check-out, inspection, corrections, closing)"
run_tests tests/sql/stay_cycle_tests.sql
echo "== running invoice and review tests (0036: partial and automatic invoices, edits with versions, voucher correction, the review list)"
run_tests tests/sql/invoices_review_tests.sql
echo "== running monitoring tests (0037: the seven checks, once each, the owner's throttle)"
run_tests tests/sql/monitors_tests.sql
run_tests tests/sql/reserved_without_booking_tests.sql
echo "== running guest and platform tests (0038–0039: two paths for guest data, bans, ratings, platform fields, groups, the stay summary, branch fields)"
run_tests tests/sql/guests_platforms_tests.sql
echo "== running lists, calendar, log, exports, report filters, task times, staff editor, forced sign-out and capability usage tests (0040–0041, Phase 6)"
run_tests tests/sql/lists_reports_tests.sql
echo "== running permissions matrix tests (0043: the owner's editable matrix, decision 71; self-escalation, decision 44)"
run_tests tests/sql/permissions_tests.sql
echo "== running Phase 7 acceptance tests (decisions 37, 38, 44, 53: branch isolation X04, G20 with manual payments, no self-escalation, D05)"
run_tests tests/sql/acceptance_tests.sql
echo "== running the review's Phase 1 tests (0052–0054: tokens by branch, money only, the AI guard, the bridge key, the front desk, money)"
run_tests tests/sql/audit_phase1_tests.sql
echo "== running review phase 2 tests (0055: the organisation, price ranges, inventory, unit numbers, invites, branches, knowledge)"
run_tests tests/sql/audit_phase2_tests.sql
echo "== running review phase 3a tests (0057: past stays, what an ended booking owes, weak key-box codes)"
run_tests tests/sql/audit_phase3_tests.sql
echo "== running review phase 4a tests (0059: the platforms apart, both occupancies, the collection rate, the period limit, every day)"
run_tests tests/sql/audit_phase4_tests.sql
echo "== running review phase 4b tests (0060: near names in the guest search, the objection and the undo on the review list)"
run_tests tests/sql/audit_phase4b_tests.sql
echo "== running review phase 5 tests (0061: Arabic counts and money in server texts, prices and filters by role, the guest phone, the lookup lock, visitor columns)"
run_tests tests/sql/audit_phase5_tests.sql
echo "== running accounting A1 tests (0062: one box and one bank account per branch, the account number rule, no posting on another branch's account)"
run_tests tests/sql/accounting_a1_tests.sql
echo "== running accounting A2/A3 tests (0063: the day's closing computed, the mandatory review, the edit window, the request after it)"
run_tests tests/sql/accounting_a2_tests.sql
echo "== running accounting A4 tests (0064: the expense voucher and its receipt, the ledger and its running balance)"
run_tests tests/sql/accounting_a4_tests.sql
echo "== running accounting A5 tests (0065: the double entry, trial balance, statements, month lock)"
run_tests tests/sql/accounting_a5_tests.sql
echo "== running accounting A6/A7 tests (0066: the bank's messages by mail, raw first, one movement, only the app's mail)"
run_tests tests/sql/accounting_a6_tests.sql
echo "== running accounting A8 tests (0067: matching the bank's movements, once, in suspense meanwhile)"
run_tests tests/sql/accounting_a8_tests.sql
echo "== running products W1 tests (0068: the catalogue by branch, ordering in the stay, payment then voucher then delivery task)"
run_tests tests/sql/products_w1_tests.sql
echo "== running tax W2 tests (0069: off by default, a switch and a rate for each of rent, services and products, what was before stays)"
run_tests tests/sql/tax_w2_tests.sql
echo "== running guest journey tests (0070: W3 the check-out options, W4 the departure and the deposit, W5 the review, W6 the alert rules)"
run_tests tests/sql/journey_tests.sql
echo "== running unit guides W7 tests (0071: a unit's way in and out shown only once approved)"
run_tests tests/sql/guides_w7_tests.sql
echo "== running accounts tests (0074: security events of sign-in and passwords, who has an account, the invitation's target)"
run_tests tests/sql/accounts_tests.sql
echo "== running unit licence tests (0075: the licence number read by the owner, the manager and the supervisor only, and changed with «definitions»)"
run_tests tests/sql/unit_license_tests.sql
echo "== running tenancy tests (0076: every row says its hotel, every branch row its branch; a row naming another hotel is refused)"
run_tests tests/sql/tenancy_tests.sql
echo "== running function scope tests (0078: every function a visitor or a staff member may call keeps to the hotel and the branch; no row points to another hotel)"
run_tests tests/sql/function_scope_tests.sql
echo "== running guest hotel tests (0080: address and phone sessions isolate hotels)"
run_tests tests/sql/guest_hotel_tests.sql
echo "== running backend hotel tests (0081: monitor, bank jobs and budgets)"
run_tests tests/sql/backend_hotel_tests.sql
echo "== running platform operator and suspension tests (0082)"
run_tests tests/sql/platform_operator_tests.sql
echo "== running hotel settings tests (0079: independent defaults for each hotel)"
run_tests tests/sql/hotel_settings_tests.sql
run_tests tests/sql/phase4_voucher_closing_tests.sql
run_tests tests/sql/phase4_controls_tests.sql
echo "== running 0130 branch delete (journey-settings cleanup) and 0131 credit-note delete gate tests (fixtures of security_tests persist to here)"
run_tests tests/sql/branch_delete_journey_0130_tests.sql
run_tests tests/sql/credit_note_delete_gate_0131_tests.sql
run_tests tests/sql/credit_note_real_invoice_0131_tests.sql
run_tests tests/sql/finance_execution_settings_tests.sql
run_tests tests/sql/finance_role_matrix_tests.sql
echo "== running WhatsApp channel and data purge tests (the purge deletes data)"
run_tests tests/sql/whatsapp_purge_tests.sql
echo "== running purge tenant isolation tests (0083)"
run_tests tests/sql/purge_scope_tests.sql
echo "== running hotel exit tests (2.12: the owner's full export, suspension, confirmed deletion, restore)"
run_tests tests/hotel-exit/hotel_exit_tests.sql
run_tests tests/hotel-exit/hotel_exit_former_owner_tests.sql
run_tests tests/hotel-exit/hotel_exit_creator_restore_tests.sql
echo "== running hotel exit 0170 tests (restore marker without replica mode, unattributed-row refusal, forged archive row)"
run_tests tests/hotel-exit/hotel_exit_0170_tests.sql
echo "== running hotel exit 0171 background restore tests (committed worker ticks, resume, failure and retry)"
run_tests tests/hotel-exit/hotel_exit_0171_tests.sql
echo "== running 0172 restore-queue pointer registration tests (FS03)"
run_tests tests/sql/hotel_exit_restore_jobs_pointer_0172_tests.sql
echo "== running 0115-0120 and 0122 isolation gap suites (before the trial-data erase, they need the seed rows)"
run_tests tests/sql/individual_read_gates_0115_0120_tests.sql
run_tests tests/sql/review_platform_scope_0119_0120_tests.sql
run_tests tests/sql/audit_direct_columns_0122_tests.sql
echo "== running trial data tests (0072, 0073: the example catalogue, and erasing all the trial data — last of all: it erases what the others left)"
run_tests tests/sql/guest_limits_settings_tests.sql
run_tests tests/sql/guest_quota_tests.sql
run_tests tests/sql/otp_limits_tests.sql
bash tests/sql/guest_quota_race.sh "$DB"
run_tests tests/sql/free_text_limits_tests.sql
run_tests tests/sql/lookup_limits_tests.sql
run_tests tests/sql/purge_trial_tests.sql

run_tests tests/sql/owner_self_signup_tests.sql

run_tests tests/sql/owner_registration_branches_tests.sql

run_tests tests/sql/owner_hotel_only_tests.sql

run_tests acceptance/backup-state-tests.sql

run_tests tests/release-proof/phase4_anomaly_six_rules_tests.sql
run_tests tests/release-proof/finance_role_scenarios_tests.sql

run_tests tests/sql/individual_permission_drafts_tests.sql
run_tests tests/sql/history_details_tests.sql
echo "== running issued-invoice correction tests (0166: credit note + replacement, copy by default, immutability, roles)"
run_tests tests/sql/invoice_correction_0166_tests.sql
run_tests tests/sql/operator_hotel_access_0167_tests.sql
run_tests tests/sql/dormant_account_report_0169_tests.sql
echo "== running platform inactivity alert tests (0165)"
run_tests tests/sql/platform_inactivity_alerts_tests.sql
run_tests tests/sql/unqualified_delete_guard_tests.sql
run_tests tests/sql/platform_inactivity_alerts_v3_tests.sql
run_tests tests/sql/platform_inactivity_alerts_bounded_tests.sql
run_tests tests/sql/page_rls_tests.sql

run_tests tests/sql/branch_read_boundaries_tests.sql
echo "== running 0150 by-staff id tests"
run_tests tests/sql/reports_by_staff_id_0150_tests.sql
echo "== running 0126 locked-month expense approval tests"
run_tests tests/sql/expense_lock_0126_tests.sql
echo "== running 0128 inbox reply add-only candidate tests"
run_tests tests/sql/inbox_reply_0128_tests.sql
echo "== running 0132 archive follows Edit tests"
run_tests tests/sql/archive_edit_0132_tests.sql
run_tests tests/sql/archive_edit_owner_fixture_0132_tests.sql
echo "== running 0133-0135 licence tests"
run_tests tests/sql/licence_0133_0135_tests.sql
echo "== running 0136 cash/knowledge/media archive tests"
run_tests tests/sql/archive_other_0136_tests.sql
run_tests tests/sql/archive_blockers_real_reservation_tests_v1.sql
echo "== running 0137 payment settings sensitive tests"
run_tests tests/sql/payment_settings_0137_tests.sql
echo "== running 0138 product family tests"
run_tests tests/sql/product_family_0138_tests.sql
echo "== running 0139 expense category tests"
run_tests tests/sql/expense_category_0139_tests.sql
echo "== running client_errors audit-logs gate tests (0140, client_errors only)"
run_tests tests/sql/client_errors_audit_gate_0140_tests.sql
echo "== running 4.13 finance role gap and chain supplements"
run_tests tests/sql/finance_role_gap_4_13_tests.sql
run_tests tests/sql/finance_role_chain_4_13_tests.sql
echo "== running 0151 staff name tests"
run_tests tests/sql/staff_name_0151_tests.sql
echo "== running 0152 profile scope tests"
run_tests tests/sql/profile_scope_0152_tests.sql
echo "== running 0159 identity number and phone repeat tests"
run_tests tests/sql/identity_unique_0159_tests.sql
echo "== running 0154 similar bookings tests"
run_tests tests/sql/similar_bookings_0154_tests.sql
echo "== running 0155 column privilege tests"
run_tests tests/sql/column_privileges_0155_tests.sql
echo "== running staff day-summary range tests (0147: period aggregation, inclusive ends, scope)"
run_tests tests/sql/day_summary_range_0147_tests.sql
echo "== running POS settlement range tests (0148: sparse period days, totals, guards)"
run_tests tests/sql/pos_settlement_range_0148_tests.sql
echo "== running person name parts tests (0141: two-letter rule, repeated-letter part)"
run_tests tests/sql/person_name_parts_0141_tests.sql
echo "== running company tax tests (0142: VAT and address validation, 0143: detail mask)"
run_tests tests/sql/company_tax_0142_0143_tests.sql
echo "== running stay restrictions tests (0158)"
run_tests tests/sql/rate_restrictions_tests.sql
echo "== running negative-value tests (plan 4.10, 0161 guard)"
run_tests tests/sql/negative_values_4_10_tests.sql

echo "== running season templates tests (0163: templates, preview-confirmed apply, conflicts, drift)"
run_tests tests/sql/season_templates_tests.sql
echo "== running rate-key coverage gate with negative controls (0164: triggers, key lines, plain writers)"
run_tests tests/sql/rate_key_coverage_0164_tests.sql
echo "== running branch-key race harness (0164: writer matrix, isolation, denials, bounded refusals; real sessions)"
bash tests/sql/branch_key_race.sh "$DB"
echo "== running invoice correction race harness (0166: one winner per invoice, distinct numbers; real sessions)"
RACE_DISPOSABLE_DB="$DB" bash tests/sql/invoice_correction_race.sh "$DB"
