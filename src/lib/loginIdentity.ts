import { parseIndividualPermissions } from "./individualPermissions";
import type { SupabaseClient } from "@supabase/supabase-js";
import type { StaffProfile } from "./auth";
import { defaultPermissions, type Permissions } from "./permissionCatalog";
import { operatorHotel } from "./operatorEntry";

export const PROFILE_LOAD_ERROR = "تعذّر التحقق من صلاحيات الحساب. أعد المحاولة، ولم يتم فتح أي صفحة.";

/** Missing is a successful empty lookup, never a transport/permission error. */
export async function readLoginIdentity(client: SupabaseClient, _uid: string): Promise<{ operator: boolean; profile: StaffProfile | null; permissions: Permissions }> {
  const operator = await client.rpc("fn_platform_operator_id");
  if (operator.error) throw new Error(PROFILE_LOAD_ERROR);
  if (operator.data) {
    // An operator inside an entered hotel acts through that hotel's system staff row (the database returns it only for an active allowlist entry,
    // a live session and an existing hotel). Without an entry, or when the hotel no longer exists, there is no hotel profile: the platform page.
    if (!operatorHotel()) return { operator: true, profile: null, permissions: defaultPermissions(null) };
    const entered = await client.rpc("fn_my_profile");
    if (entered.error) throw new Error(PROFILE_LOAD_ERROR);
    const prof = entered.data as StaffProfile | null;
    // The hotel's system row is inactive by design (it can never sign in); the database returned it for this operator's entry, so the screens treat it as the acting profile.
    if (!prof) return { operator: true, profile: null, permissions: defaultPermissions(null) };
    const perms = await client.rpc("fn_my_permissions", {});
    const q = perms.data as { allowed?: unknown; full?: unknown; sees_money?: boolean; page_access?: unknown } | null;
    if (perms.error || !q || !Array.isArray(q.allowed) || !q.allowed.every(c => typeof c === "string") || !Array.isArray(q.full) || !q.full.every(c => typeof c === "string")) throw new Error(PROFILE_LOAD_ERROR);
    return { operator: true, profile: { ...prof, is_active: true }, permissions: { pageAccess: parseIndividualPermissions(q.page_access), allowed: new Set(q.allowed), full: new Set(q.full), seesMoney: !!q.sees_money } };
  }
  const lookup = () => client.rpc("fn_my_profile");
  let result = await lookup();
  if (result.error) throw new Error(PROFILE_LOAD_ERROR);
  if (!result.data) {
    const claim = await client.rpc("fn_claim_staff_profile", { p_full_name: null });
    if (claim.error) throw new Error(PROFILE_LOAD_ERROR);
    result = await lookup();
    if (result.error) throw new Error(PROFILE_LOAD_ERROR);
  }
  const profile = result.data as StaffProfile | null;
  if (!profile || !profile.is_active) return { operator: false, profile, permissions: defaultPermissions(null) };
  const permissions = await client.rpc("fn_my_permissions", {});
  const p = permissions.data as { allowed?: unknown; full?: unknown; sees_money?: boolean; page_access?: unknown } | null;
  if (permissions.error || !p || !Array.isArray(p.allowed) || !p.allowed.every(c => typeof c === "string") || !Array.isArray(p.full) || !p.full.every(c => typeof c === "string")) throw new Error(PROFILE_LOAD_ERROR);
  return { operator: false, profile, permissions: { pageAccess: parseIndividualPermissions(p.page_access), allowed: new Set(p.allowed), full: new Set(p.full), seesMoney: !!p.sees_money } };
}
