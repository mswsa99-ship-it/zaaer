import { describe, it, expect } from "vitest";
import { canReadGuestRows } from "../../src/lib/guestReadAccess";
const ind = (pages: Record<string, { view: boolean }>) => ({ mode: "individual", pages }) as never;
const leg = { mode: "legacy", pages: {} } as never;
const g = (p: string) => ind({ [p]: { view: true } });
// [case, role, access, expected rows from the DB parity run (guest-read-parity.out)]
const cases: [string, string, unknown, boolean][] = [
 ["1 legacy owner","owner",leg,true],["2 legacy manager","manager",leg,true],["3 legacy supervisor","supervisor",leg,true],["4 legacy finance","finance",leg,true],
 ["5 legacy housekeeping","housekeeping",leg,false],
 ["7 individual owner {}","owner",ind({}),true],["8 individual manager {}","manager",ind({}),false],["21 individual finance {}","finance",ind({}),false],
 ["9 identity-verification","housekeeping",g("/staff/identity-verification"),true],
 ["10 canonical reservations","housekeeping",g("/staff/reservations"),true],
 ["11 arrivals","housekeeping",g("/staff/arrivals"),true],["12 payments","housekeeping",g("/staff/payments"),true],
 ["13 access-approvals","housekeeping",g("/staff/access-approvals"),true],["14 dashboard","housekeeping",g("/staff/dashboard"),true],["15 rooms","housekeeping",g("/staff/rooms"),true],
 ["16 non-listed tickets","housekeeping",g("/staff/tickets"),false],["17 no grants","housekeeping",ind({}),false],
 ["22 literal :id key","housekeeping",g("/staff/reservations/:id"),false],
 ["19 disabled row manager (legacy)","manager",leg,true],["20 disabled row housekeeping grant (legacy)","housekeeping",{ mode: "legacy", pages: { "/staff/arrivals": { view: true } } },false],
];
describe("canReadGuestRows vs DB parity", () => {
 for (const [n, r, a, e] of cases) it(n, () => expect(canReadGuestRows(r, a as never)).toBe(e));
 it("unknown access is false", () => { expect(canReadGuestRows("owner", undefined)).toBe(false); });
 it("null role legacy false", () => { expect(canReadGuestRows(null, leg)).toBe(false); });
});
