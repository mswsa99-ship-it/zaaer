# Backup scheduling and drill runbook (item 7.1) - proposal, nothing here is active

Status: local code and synthetic tests only. No schedule, secret, account or destination has been set up by this runbook.

## Proven vs not proven
Proven by the executor (reported, not re-run here): encrypted private Drive backup of 117 public tables / 443 rows plus a 114-row registry, restore content hash on all 117, column ACL pack 171, decrypt and hash round trip.
Not proven: Auth settings, Storage file contents, non-public schema fingerprints, any scheduled run, any monthly drill, the owner-visible "last backup" stamp, failure alerts.

## Cadence (proposed)
- Weekly backup: Sunday 02:15 UTC. `scripts/backup/backup.sh` then `verify-remote.sh` on the downloaded copy.
- Monthly restore drill: day 1, 03:15 UTC, `restore-drill.sh` into a scratch database, then `coverage-report.sh`.
- Prune: `prune.sh` dry run first; apply only after the first verified remote copy.
The cron lines in `.github/workflows/backup.yml.proposed` stay commented until the owner approves activation.

## Needs the owner must supply (unsupported by this repo)
1. Drive destination and its credential. Repo text that says "approved" is not owner approval; confirm with the owner directly.
2. Encryption passphrase file, stored and escrowed by the owner. Losing it makes every archive unreadable.
3. Database URI for the dump and a separate one for the scratch restore.
4. Failure alert route (who gets told, by what channel). Without it a failed run is silent.
5. Storage: service credential and destination for file bytes; see `storage-inventory.example.sh`.
6. Auth settings and Edge function code/secrets: export from the platform by the owner; not reachable from SQL.

## Owner-visible "last backup" stamp (spec only, not mine to build)
Backup state already goes through `fn_backup_run_start` / `fn_backup_run_finish`. An admin screen needs a read-only view over the latest row with status `success` (time, size, table and row counts, verification result) and a red state when older than 8 days. Needs a migration and a UI owner.

## First-run checklist (after approval)
Run one manual backup, one `verify-remote.sh` on the downloaded file, one restore drill, record the real results. Only then call the drill real. Local synthetic runs are never reported as real drills.

## Scope, restore prerequisites and recovery limits (added with the safety correction)

Evidence labels: **real-data local** = run on a local PostgreSQL 17.12 restore of the real 2026-11-29 02:19 dump (never a hosted database); **harness** = pg-harness.sh on its own throwaway PG17 cluster; **unit** = vitest, no database. CI runs PG16, hosted is PG17.11; neither was exercised by these runs.

- **Dump scope.** `backup.sh` dumps only `BACKUP_SCHEMAS` (default `public auth storage supabase_migrations`). Names are validated; `vault` and platform-internal schemas are refused. The scope is written into the run's verification string (`schemas=...`).
- **Not in the backup (recovery limits, not a user waiver):** storage object bytes (only the `storage` metadata tables), edge function code, project config and secrets, the `vault`, `realtime` and `cron` schemas, `zz_first_attempt`, extensions themselves, and roles.
- **Restore prerequisites.** The target must be a UTF8 database (checked) and already hold the Supabase roles named in the dump's grants, and a schema `extensions` with `pgcrypto` and `btree_gist` (override with `BACKUP_RESTORE_REQUIRE_EXTENSIONS`). `restore-preflight.sh` checks this and stops with a named reason before restoring anything.
- **Restore is atomic.** `restore.sh` removes only the single `SCHEMA - public` entry from the dump table of contents (`restore-toc.py`, exact field match, at most one) and restores the rest with `--single-transaction --exit-on-error`. Any error rolls the whole restore back, so a failed restore leaves no partial data. Messages are pinned to English (`LC_ALL=C`, `lc_messages=C`) and nothing parses them. A failed restore into a non-empty target (overwrite allowed) rolls back too.
- **Evidence.** Original scripts on the real-data copy: backup ok, restore drill FAILED. Patched: backup ok (118 tables, 586 rows), restore drill PASS. Harness: original 0 failures; patched without target preparation 3 failures (missing `extensions`); patched with prepared targets and new scenarios H12-H18, 0 failures. Unit: 26 tests pass (BK18-20 cover restore-toc.py).
- **Not activated.** No schedule runs. Cadence, retention, alert route, runner and the organization id for `backup_runs` rows are undecided by the user. Local drills are not real drills; the first real drill needs the vault passphrase and a restore target the user approves.
