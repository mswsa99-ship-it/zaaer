import { describe, it, expect } from "vitest";
import { canReadGuestRows } from "../../src/lib/guestReadAccess";
import { stageFinished, guestsKnown } from "../../src/lib/stageFinished";
const ok = { verification_status: "verified", data_submitted: true };
const base = { status: "checked_in", identity_status: "verified", payment_status: "paid", has_room: true, canMoney: true, guestsReadable: true, doneN: 3, missingGuests: 0, guests: [ok] };
describe("a reservation stage folds only when its sections have nothing left", () => {
  it("everything met: identity and money fold, stay stays open", () => expect(stageFinished(base)).toEqual({ identity: true, payment: true, stay: false }));
  it("a counted guest still missing keeps identity open even though the booking is verified", () => expect(stageFinished({ ...base, missingGuests: 1 }).identity).toBe(false));
  it("one guest not verified, or without data, keeps identity open", () => {
    expect(stageFinished({ ...base, guests: [ok, { verification_status: "data_submitted", data_submitted: true }] }).identity).toBe(false);
    expect(stageFinished({ ...base, guests: [ok, { verification_status: "verified", data_submitted: false }] }).identity).toBe(false);
  });
  it("the strip at 2+ is not enough: booking identity not verified keeps it open", () => expect(stageFinished({ ...base, identity_status: "pending_supervisor" }).identity).toBe(false));
  it("money: owing in any of the lists' owing states keeps it open; no unit keeps it open", () => {
    for (const p of ["pending", "processing", "failed", "partially_paid"]) expect(stageFinished({ ...base, payment_status: p }).payment).toBe(false);
    expect(stageFinished({ ...base, has_room: false }).payment).toBe(false);
  });
  it("a viewer without the money capability never gets the money stage called finished", () => expect(stageFinished({ ...base, canMoney: false }).payment).toBe(false));
  it("stay folds only when closed", () => expect(stageFinished({ ...base, status: "closed", doneN: 5 }).stay).toBe(true));
  it("payment folds only on a state that says nothing is left to collect", () => {
    for (const ok of ["paid", "overpaid", "refunded"]) expect(stageFinished({ ...base, payment_status: ok }).payment).toBe(true);
    for (const no of ["pending", "processing", "failed", "partially_paid", null, undefined, "", "something_new"]) expect(stageFinished({ ...base, payment_status: no as never }).payment).toBe(false);
  });
  it("a viewer who cannot read the guest rows never gets the identity stage called finished", () => expect(stageFinished({ ...base, guestsReadable: false }).identity).toBe(false));
  it("guestsKnown: rows are evidence; an empty list only counts where the effective read access says so", () => {
    expect(guestsKnown(2, false)).toBe(true);
    expect(guestsKnown(0, true)).toBe(true);
    expect(guestsKnown(0, false)).toBe(false);
  });
  const ind = (pages: Record<string, { view: boolean }>) => ({ mode: "individual" as const, revision: 1, pages, sensitive: [], homePage: null });
  it("canReadGuestRows follows the 0113 policy: legacy by role, individual-mode by a page grant (not by role)", () => {
    const legacy = { mode: "legacy" as const, revision: 0, pages: {}, sensitive: [], homePage: null };
    for (const r of ["owner", "manager", "supervisor", "finance"]) expect(canReadGuestRows(r, legacy)).toBe(true);
    expect(canReadGuestRows("housekeeping", legacy)).toBe(false);
    expect(canReadGuestRows(null, legacy)).toBe(false);
    // permissions not loaded: unknown, never "none registered"
    expect(canReadGuestRows("owner", undefined)).toBe(false);
    // individual mode: an owner or manager with no listed grant reads nothing, a housekeeping account with one listed grant reads
    expect(canReadGuestRows("manager", ind({ "/staff/housekeeping": { view: true } }))).toBe(false);
    expect(canReadGuestRows("owner", ind({}))).toBe(true);   // the database lets the owner through in individual mode
    expect(canReadGuestRows("housekeeping", ind({ "/staff/arrivals": { view: true } }))).toBe(true);
    expect(canReadGuestRows("housekeeping", ind({ "/staff/arrivals": { view: false } }))).toBe(false);
  });
  it("canReadGuestRows matches the 22-case SQL parity table (individual mode, every listed page, canonical key, owner, non-listed, no grants)", () => {
    for (const pg of ["/staff/identity-verification", "/staff/arrivals", "/staff/payments", "/staff/access-approvals", "/staff/dashboard", "/staff/rooms"]) expect(canReadGuestRows("housekeeping", ind({ [pg]: { view: true } }))).toBe(true);   // cases 9, 11-15
    expect(canReadGuestRows("housekeeping", ind({ "/staff/reservations": { view: true } }))).toBe(true);      // case 10: the canonical page the detail route maps to
    expect(canReadGuestRows("housekeeping", ind({ "/staff/reservations/:id": { view: true } }))).toBe(false);  // case 22: the literal detail key is not what the server stores
    expect(canReadGuestRows("housekeeping", ind({ "/staff/tickets": { view: true } }))).toBe(false);          // case 16
    expect(canReadGuestRows("housekeeping", ind({}))).toBe(false);                                            // case 17
    expect(canReadGuestRows("manager", ind({}))).toBe(false);                                                 // case 8
    expect(canReadGuestRows("finance", ind({}))).toBe(false);                                                 // case 21
    expect(canReadGuestRows("owner", ind({}))).toBe(true);                                                    // case 7
  });
});
