-- 0173 (DRAFT, not applied anywhere): record the two activity columns of public.hotel_exit_restore_jobs (created by 0171) in
-- platform_activity_inventory. Without these rows the live inventory (tables with organization_id and a timestamp column) differs from the
-- recorded one, so fn_platform_activity_live_inventory_hash() <> fn_platform_activity_recorded_inventory_hash() and every inactivity
-- alert (fn_platform_inactivity_alerts, fn_platform_hotels, 0169 dormancy report) reads NULL / schema_drift_unverified_inventory.
-- Additive: two inventory rows, class 'system' (background restore bookkeeping, not account interaction), not included in activity.
insert into public.platform_activity_inventory(table_name, column_name, writer_class, included, note) values
  ('hotel_exit_restore_jobs', 'created_at', 'system', false, 'background restore job bookkeeping (0171); written by the restore worker, not account interaction'),
  ('hotel_exit_restore_jobs', 'updated_at', 'system', false, 'same as created_at')
on conflict (table_name, column_name) do nothing;
