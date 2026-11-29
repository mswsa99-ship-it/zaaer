// Finance in workspaces: grouping only. Every finance page stays reachable under its own gate; nothing is added or lost.
import { describe, it, expect } from "vitest";
import { ALL_STAFF, FINANCE_WORKSPACES, PAGES, canOpen, financeWorkspaces, hubTabs, pageFor, type Allows } from "../../src/lib/nav";

const OLD_FINANCE = ["/staff/payments", "/staff/orders", "/staff/expenses", "/staff/ledger", "/staff/accounts", "/staff/bank", "/staff/pos-settlement", "/staff/day-summary", "/staff/day-close", "/admin/review"];
const caps = (codes: string[]): Allows => ({ can: (c) => codes.includes(c), canFull: (c) => codes.includes(c) });
describe("finance workspaces", () => {
  it("every old finance tab except the moved platform check sits in exactly one workspace", () => {
    const all = FINANCE_WORKSPACES.flatMap((w) => [...w.members]);
    expect([...all].sort()).toEqual([...OLD_FINANCE].sort());
    expect(new Set(all).size).toBe(all.length);
  });
  it("the platform check moved to the guest centre with the same gate", () => {
    const p = PAGES.find((x) => x.path === "/staff/platforms")!;
    expect(p.hub).toBe("guest"); expect(p.roles).toEqual(["owner", "manager", "supervisor"]); expect(p.cap).toBeUndefined();
    expect(hubTabs("finance", "owner").some((t) => t.path === "/staff/platforms")).toBe(false);
    expect(hubTabs("guest", "supervisor").some((t) => t.path === "/staff/platforms")).toBe(true);
    expect(hubTabs("guest", "finance").some((t) => t.path === "/staff/platforms")).toBe(false);
  });
  it("the owner-only review is its own workspace and only the owner gets it", () => {
    expect(FINANCE_WORKSPACES.find((w) => w.id === "review")!.members).toEqual(["/admin/review"]);
    for (const role of ALL_STAFF) expect(financeWorkspaces(role).some((w) => w.id === "review")).toBe(role === "owner" || canOpen(role, "/admin/review"));
  });
  for (const role of ALL_STAFF) for (const [name, allows] of [["role table", undefined], ["no caps", caps([])]] as const) {
    it(`${role} / ${name}: workspaces list exactly the finance tabs the old bar listed`, () => {
      const old = hubTabs("finance", role, allows).map((t) => t.path).sort();
      const now = financeWorkspaces(role, allows).flatMap((w) => w.tabs.map((t) => t.path)).sort();
      expect(now).toEqual(old);
      for (const path of now) expect(canOpen(role, path, allows)).toBe(true);
    });
  }
  it("individual mode: only granted pages appear", () => {
    const a: Allows = { can: () => false, canFull: () => false, pageAccess: { mode: "individual", revision: 1, sensitive: [], homePage: null, pages: { "/staff/bank": { view: true }, "/staff/day-close": { view: true } } } };
    expect(financeWorkspaces("manager", a).flatMap((w) => w.tabs.map((t) => t.path)).sort()).toEqual(["/staff/bank", "/staff/day-close"]);
  });
  it("old routes still resolve", () => { for (const p of [...OLD_FINANCE, "/staff/platforms"]) expect(pageFor(p)).toBeTruthy(); });
});
