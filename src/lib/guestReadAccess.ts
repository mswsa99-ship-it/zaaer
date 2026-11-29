import { individualAllows, type IndividualPermissions } from "./individualPermissions";

/** The pages whose read grant opens reservation_guests (policy staff_resguests_select, migration 0113, the last statement on that table's select rule). */
export const GUEST_ROW_PAGES = ["/staff/identity-verification", "/staff/reservations/:id", "/staff/arrivals", "/staff/payments", "/staff/access-approvals", "/staff/dashboard", "/staff/rooms"] as const;
/**
 * The same predicate the policy applies, from what the page already holds. Truth table (fn_user_access_mode / fn_page_read_grant / fn_user_page_can, live and 0113):
 *   access not loaded (undefined)        -> unknown: false, so an empty list is never read as "none registered"
 *   mode legacy                          -> role owner, manager, supervisor or finance
 *   mode individual, role owner          -> true (fn_user_page_can returns true for the owner)
 *   mode individual, any other role      -> a view grant on one of GUEST_ROW_PAGES
 * (The reservation's branch scope is already true for a page that loaded.)
 */
export function canReadGuestRows(role: string | null | undefined, access: IndividualPermissions | undefined): boolean {
  if (!access) return false;
  if (access.mode === "individual") return role === "owner" || GUEST_ROW_PAGES.some((p) => individualAllows(access, p, "view"));
  return ["owner", "manager", "supervisor", "finance"].includes(role ?? "");
}
