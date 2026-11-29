// «الضيوف»: a chip appears exactly when the old route opens; the old routes stay in the table.
import { describe, it, expect } from "vitest";
import { ALL_STAFF, GUEST_CHIPS, PAGES, canOpen, guestChips, type Allows } from "../../src/lib/nav";

const ROLES = ["owner", "manager", "supervisor", "finance", "reception", "housekeeping", "maintenance"];
const caps = (codes: string[]): Allows => ({ can: (c) => codes.includes(c), canFull: (c) => codes.includes(c) });
describe("guest chips keep every old gate", () => {
  it("every chip points at a route that still exists", () => { for (const c of GUEST_CHIPS) expect(PAGES.some((p) => p.path === c.path)).toBe(true); });
  for (const role of ROLES) for (const [name, allows] of [["role table", undefined], ["no caps", caps([])], ["all caps", caps(["identity.approve", "guest.enter", "checkin", "code.deliver", "voucher.receipt", "voucher.refund", "invoice.issue", "res.create"])]] as const) {
    it(`${role} / ${name}`, () => {
      const shown = guestChips(role, allows).map((c) => c.path);
      for (const c of GUEST_CHIPS) expect(shown.includes(c.path)).toBe(canOpen(role, c.path, allows));
    });
  }
  it("individual mode: only pages with view are chips", () => {
    const a: Allows = { can: () => false, canFull: () => false, pageAccess: { mode: "individual", revision: 1, sensitive: [], homePage: null, pages: { "/staff/payments": { view: true } } } };
    expect(guestChips("manager", a).map((c) => c.id)).toEqual(["payments"]);
  });
  it("platforms chip stays owner/manager/supervisor", () => { expect(guestChips("finance").some((c) => c.id === "platforms")).toBe(false); expect(guestChips("supervisor").some((c) => c.id === "platforms")).toBe(true); });
  it("host route (/staff/arrivals) is the old gate: open to all staff, so hosting widens nothing", () => {
    expect(PAGES.find((p) => p.path === "/staff/arrivals")!.roles).toEqual(ALL_STAFF);
    for (const role of ALL_STAFF) expect(canOpen(role, "/staff/arrivals")).toBe(true);
  });
  // each old page alone, and none, in individual mode: the chips are exactly the openable pages
  const only = (paths: string[]): Allows => ({ can: () => false, canFull: () => false, pageAccess: { mode: "individual", revision: 1, sensitive: [], homePage: null, pages: Object.fromEntries(paths.map((p) => [p, { view: true }])) } });
  for (const c of GUEST_CHIPS) it(`individual, only ${c.path}`, () => { expect(guestChips("manager", only([c.path])).map((x) => x.id)).toEqual([c.id]); });
  it("individual, none", () => { expect(guestChips("manager", only([]))).toEqual([]); });
  it("owner bypasses the matrix as before", () => { expect(guestChips("owner", only([])).length).toBe(GUEST_CHIPS.length); });
});
