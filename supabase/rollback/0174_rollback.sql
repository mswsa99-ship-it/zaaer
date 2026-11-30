-- 0174 rollback. Disable operator-email UI/edge before use. Does NOT revert actual Auth/profile changes or delete audit events.
-- Store the sync ledger in the verified backup first; unresolved Auth/profile drift must be reconciled explicitly.
begin;
drop function fn_platform_reveal_guest(uuid);
drop function fn_platform_staff_email_set(uuid,text);
drop function fn_platform_staff_email_pending(uuid);
drop function fn_platform_staff_email_synced(uuid);
drop function fn_platform_staff_email_repair_begin(uuid,boolean);
drop table platform_email_sync;
commit;
