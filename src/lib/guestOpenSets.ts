import type { ReservationCard } from "./hooks";
import type { GuestChipId } from "./nav";

/**
 * What each old guest list calls «still to do» (the pages use these same predicates, so the unified list cannot drift from them).
 * Follow-ups (nights unpaid past their deadline, departures not closed) come from fn_stay_followups, not from the reservation rows,
 * so they stay on their own chip.
 */
type R = Pick<ReservationCard, "status" | "check_in" | "check_out" | "identity_status" | "access_status" | "payment_status">;
const ACTIVE = ["pending_verification", "confirmed", "checked_in"];
const LIVE = ["pending_verification", "confirmed", "checked_in", "checked_out"];
const OWING = ["pending", "processing", "failed", "partially_paid"];

export const isIdentityOpen = (r: R) => ACTIVE.includes(r.status) && (r.identity_status === "data_submitted" || r.identity_status === "pending_supervisor");
export const isArrivalOpen = (r: R, today: string) => ["confirmed", "pending_verification"].includes(r.status) && r.check_in <= today;   // today's and the late ones
export const isAccessArrivalOpen = (r: R, today: string) => ["confirmed", "pending_verification"].includes(r.status) && r.check_in <= today && r.check_out > today && r.identity_status === "verified";
export const isAwaitingCode = (r: R) => r.status === "checked_in" && (r.access_status === "approved" || r.access_status === "delivery_pending");
export const isPaymentOpen = (r: Pick<R, "status" | "payment_status">) => LIVE.includes(r.status) && OWING.includes(r.payment_status ?? "");

/** Evidence-positive: the payment states the schema defines as nothing left to collect (enum payment_status: paid, overpaid, refunded). A null or unknown value is neither open nor settled. */
const SETTLED = ["paid", "overpaid", "refunded"];
export const isPaymentSettled = (r: { status: string; payment_status: string | null | undefined }) => LIVE.includes(r.status) && SETTLED.includes(r.payment_status ?? "");

export const NEEDS_REASON: Record<Exclude<GuestChipId, "followups" | "platforms">, string> = {
  identity: "مطابقة الهوية", arrivals: "وصول اليوم أو متأخر", access: "الوصول أو تسليم الرمز", payments: "غير مسدَّد",
};
/** The reservations that wait on something, once each, with the reasons; only for the lists the person may open. */
export function needsAction<T extends R & { id: string }>(rows: T[], allowed: ReadonlyArray<GuestChipId>, today: string): Array<{ r: T; reasons: string[] }> {
  const on = (c: GuestChipId) => allowed.includes(c);
  const out: Array<{ r: T; reasons: string[] }> = [];
  for (const r of rows) {
    const reasons: string[] = [];
    if (on("identity") && isIdentityOpen(r)) reasons.push(NEEDS_REASON.identity);
    if (on("arrivals") && isArrivalOpen(r, today)) reasons.push(NEEDS_REASON.arrivals);
    if (on("access") && (isAccessArrivalOpen(r, today) || isAwaitingCode(r))) reasons.push(NEEDS_REASON.access);
    if (on("payments") && isPaymentOpen(r)) reasons.push(NEEDS_REASON.payments);
    if (reasons.length) out.push({ r, reasons });
  }
  return out;
}
