// The unified «يحتاج إجراء» list loses nothing the old lists called open, adds nothing they did not, and honours each list's gate.
import { describe, it, expect } from "vitest";
import { isAccessArrivalOpen, isArrivalOpen, isAwaitingCode, isIdentityOpen, isPaymentOpen, needsAction } from "../../src/lib/guestOpenSets";
import type { GuestChipId } from "../../src/lib/nav";

const TODAY = "2026-11-29", Y = "2026-11-28", T = "2026-11-30";
const STATUS = ["draft", "pending_verification", "confirmed", "checked_in", "checked_out", "closed", "cancelled", "no_show", "rejected"];
const IDENT = ["not_started", "data_submitted", "pending_supervisor", "verified", "rejected"];
const ACCESS = ["none", "approved", "delivery_pending", "delivered", "acknowledged", "key_handed"];
const PAY = [null, "pending", "processing", "failed", "partially_paid", "paid"];
const DATES: Array<[string, string]> = [[Y, TODAY], [TODAY, T], [T, "2026-12-02"], [Y, Y], ["2026-11-20", Y]];
const rows = STATUS.flatMap((status) => IDENT.flatMap((identity_status) => ACCESS.flatMap((access_status) => PAY.flatMap((payment_status) => DATES.map(([check_in, check_out], i) => ({ id: `${status}|${identity_status}|${access_status}|${payment_status}|${i}`, status, identity_status, access_status, payment_status, check_in, check_out }))))));
const ALL: GuestChipId[] = ["identity", "arrivals", "access", "payments", "followups", "platforms"];
const ids = (xs: Array<{ r: { id: string } }>) => new Set(xs.map((x) => x.r.id));

describe("needs-action union over a full state grid", () => {
  it("everything any old open list shows is in the union", () => {
    const u = ids(needsAction(rows, ALL, TODAY));
    for (const r of rows) if (isIdentityOpen(r) || isArrivalOpen(r, TODAY) || isAccessArrivalOpen(r, TODAY) || isAwaitingCode(r) || isPaymentOpen(r)) expect(u.has(r.id)).toBe(true);
  });
  it("nothing outside them is in the union, and each row appears once", () => {
    const list = needsAction(rows, ALL, TODAY);
    expect(new Set(list.map((x) => x.r.id)).size).toBe(list.length);
    for (const { r } of list) expect(isIdentityOpen(r) || isArrivalOpen(r, TODAY) || isAccessArrivalOpen(r, TODAY) || isAwaitingCode(r) || isPaymentOpen(r)).toBe(true);
  });
  for (const only of ["identity", "arrivals", "access", "payments"] as const) it(`a person with only the ${only} list sees only that list's reasons`, () => {
    const list = needsAction(rows, [only], TODAY);
    const pred = { identity: isIdentityOpen, arrivals: (r: typeof rows[0]) => isArrivalOpen(r, TODAY), access: (r: typeof rows[0]) => isAccessArrivalOpen(r, TODAY) || isAwaitingCode(r), payments: isPaymentOpen }[only];
    expect(ids(list)).toEqual(new Set(rows.filter(pred).map((r) => r.id)));
    for (const x of list) expect(x.reasons).toHaveLength(1);
  });
  it("no lists, nothing; follow-ups and platforms add no reservation rows", () => {
    expect(needsAction(rows, [], TODAY)).toEqual([]);
    expect(needsAction(rows, ["followups", "platforms"], TODAY)).toEqual([]);
  });
  it("the payments rule that the next-step engine skips (confirmed, owing) is covered", () => {
    const r = { id: "x", status: "confirmed", identity_status: "verified", access_status: "none", payment_status: "partially_paid", check_in: T, check_out: "2026-12-02" };
    expect(needsAction([r], ["payments"], TODAY).map((x) => x.reasons[0])).toEqual(["غير مسدَّد"]);
  });
});
