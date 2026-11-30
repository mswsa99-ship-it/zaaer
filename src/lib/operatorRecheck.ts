import { recheckStillCurrent } from "./operatorEntry";

type Res = { data: unknown; error: unknown };
export interface RecheckDeps<P> {
  rpc: (fn: string) => PromiseLike<Res>;
  loadPermissions: () => Promise<P>;
  getOrg: () => string | null;
  getToken: () => number;
  isSignedIn: () => boolean;
  hasRole: () => boolean;
  /** the operator is no longer allowed: sign out with the «revoked» word */
  onRevoked: () => Promise<void>;
  /** the entered hotel is gone or exited: end the entry, the screens return to the platform page */
  onHotelGone: () => void;
  onPermissions: (p: P) => void;
}
/** The periodic/focus check for an operator inside a hotel (no staff row of their own). Every await is followed by a context check:
 *  an answer that belongs to a hotel, profile load or session that has since changed is dropped. Returns what it did. */
export async function recheckEnteredOperator<P>(d: RecheckDeps<P>): Promise<"stale" | "revoked" | "hotel_gone" | "permissions" | "unchanged" | "error"> {
  const snap = { org: d.getOrg(), token: d.getToken() };
  const current = () => recheckStillCurrent(snap, { org: d.getOrg(), token: d.getToken(), signedIn: d.isSignedIn() });
  const op = await d.rpc("fn_platform_operator_id");
  if (!current()) return "stale";
  if (!op.error && !op.data) { await d.onRevoked(); return "revoked"; }
  const mine = await d.rpc("fn_my_profile");
  if (!current()) return "stale";
  if (op.error || mine.error) return "error";
  if (!mine.data) { d.onHotelGone(); return "hotel_gone"; }
  if (!d.hasRole()) return "unchanged";
  const next = await d.loadPermissions();
  if (!current()) return "stale";
  d.onPermissions(next);
  return "permissions";
}
