// Contract of «السياسات» inside «قاعدة المعرفة»: no gate changes, nothing becomes unreachable, nothing new becomes reachable.
import { describe, it, expect } from "vitest";
import { ALL_STAFF, PAGES, canOpen, groupedMenu, hubTabs, pageAllowed, policiesPlacement, type Allows } from "../../src/lib/nav";

const POL = "/admin/policies"; const KB = "/admin/knowledge";
const page = (path: string) => PAGES.find((p) => p.path === path)!;
const indiv = (pages: Record<string, { view: boolean }>): Allows => ({ can: () => false, canFull: () => false, pageAccess: { mode: "individual", pages } as never });
const MATRIX: Array<[string, Allows | undefined]> = [
  ["role table (no matrix)", undefined],
  ["individual: policies only", indiv({ [POL]: { view: true } })],
  ["individual: knowledge only", indiv({ [KB]: { view: true } })],
  ["individual: both", indiv({ [POL]: { view: true }, [KB]: { view: true } })],
  ["individual: neither", indiv({})],
  ["caps: knowledge only", { can: (c) => c === "knowledge", canFull: () => false }],
  ["caps: all", { can: () => true, canFull: () => true }],
];
const ROLES = [...ALL_STAFF] as string[];

describe("policies section contract", () => {
  for (const role of ROLES) for (const [name, allows] of MATRIX) {
    it(`${role} / ${name}`, () => {
      const canKb = canOpen(role, KB, allows);
      const canPol = canOpen(role, POL, allows);
      const tabs = hubTabs("property", role, allows).map((t) => t.path);
      // the standalone tab is absent exactly when the person can reach the knowledge page (where the section lives)
      if (tabs.includes(KB)) expect(tabs).not.toContain(POL);
      // a person with policies and no knowledge keeps the policies entry
      if (canPol && !canKb) expect(tabs).toContain(POL);
      // nothing new becomes listed: every tab is a page the person may open
      for (const t of tabs) expect(pageAllowed(page(t), role, allows)).toBe(true);
      // placement is one rule for the redirect, the section and the tabs
      const where = policiesPlacement(role, allows);
      expect(where).toBe(!canPol ? "none" : canKb ? "section" : "page");
      // never lost: a person who could open policies still reaches its content (section or its own page)
      if (canPol) expect(where === "section" || where === "page").toBe(true);
      // never gained: nobody gets the section without having been able to open the policies page
      if (where === "section") expect(canPol).toBe(true);
      // the menu entry for the property centre exists whenever any of its pages was listed before
      const entry = groupedMenu(role, allows).top.find((t) => t.label === "بيانات المنشأة");
      const listedBefore = [KB, POL, "/admin/branches"].some((p) => hubTabs("property", role, allows).some((t) => t.path === p) || false);
      expect(!!entry).toBe(listedBefore);
    });
  }
  it("route resolution per person: policies-only never loses the page, knowledge-only never gains the section", () => {
    for (const role of ROLES) {
      const polOnly = indiv({ [POL]: { view: true } }); const kbOnly = indiv({ [KB]: { view: true } });
      if (role !== "owner") {
        expect(canOpen(role, POL, polOnly)).toBe(true);
        expect(canOpen(role, KB, polOnly)).toBe(false);   // so /admin/policies keeps rendering the page itself
        expect(canOpen(role, POL, kbOnly)).toBe(false);   // so the section is not shown
        expect(canOpen(role, KB, kbOnly)).toBe(true);
      }
    }
  });
  it("placement for the three people the matrix names", () => {
    expect(policiesPlacement("manager", indiv({ [POL]: { view: true } }))).toBe("page");
    expect(policiesPlacement("manager", indiv({ [KB]: { view: true } }))).toBe("none");
    expect(policiesPlacement("manager", indiv({ [POL]: { view: true }, [KB]: { view: true } }))).toBe("section");
    expect(policiesPlacement("manager", indiv({}))).toBe("none");
  });
  it("supervisor: role table lists both pages, section and redirect apply, no extra page appears", () => {
    expect(canOpen("supervisor", POL)).toBe(true);
    expect(canOpen("supervisor", KB)).toBe(true);
    expect(hubTabs("property", "supervisor").map((t) => t.path)).not.toContain(POL);
  });
});
