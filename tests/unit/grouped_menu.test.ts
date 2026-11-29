import { expect, it } from "vitest";
import { groupedMenu, unifiedMenu, topLevelCount, pageAllowed, staffMenu, bottomTabPrefs, orderTopForRole, pageFor } from "../../src/lib/nav";
import { pickTabs } from "../../src/components/BottomTabs";
import { defaultPermissions } from "../../src/lib/permissionCatalog";

const ROLES = ["owner", "manager", "supervisor", "finance", "housekeeping"];
function allowsFor(role: string) {
  const permissions = defaultPermissions(role);
  return { can: (c: string) => permissions.allowed.has(c), canFull: (c: string) => permissions.full.has(c) };
}
// reachable page set of a grouped menu. A member counts only for the property centre and for the home entry, and the home entry
// counts the operations page ONLY when its members are exactly [rooms, dashboard] (no blanket allowance)
const HOME_MEMBERS = ["/staff/rooms", "/staff/dashboard"];
function reach(g: ReturnType<typeof groupedMenu>) {
  return [...new Set([...g.top.flatMap((p) => [p.path, ...(p.label === "بيانات المنشأة" || (p.path === "/staff/rooms" && JSON.stringify(p.members) === JSON.stringify(HOME_MEMBERS)) ? p.members ?? [] : [])]), ...g.adminGroups.flatMap((x) => x.items.map((p) => p.path))])].sort();
}
const indiv = (...pages: string[]) => ({ can: () => false, canFull: () => false, pageAccess: { mode: "individual" as const, revision: 1, sensitive: [], homePage: null, pages: Object.fromEntries(pages.map((p) => [p, { view: true }])) } });
it.each(ROLES)("NV91 grouping keeps every page of the flat menu reachable and adds none (%s)", (role) => {
  const allows = allowsFor(role);
  const flat = unifiedMenu(role, allows).map((p) => p.path).sort();
  const g = groupedMenu(role, allows);
  const grouped = reach(g);
  const foldedPolicies = flat.includes("/admin/knowledge") ? "/admin/policies" : null;
  expect(grouped).toEqual(flat.filter((p) => p !== "/admin/reservations" && p !== foldedPolicies));
});
it.each(ROLES)("NV91-A reachable page set of the staff entries is identical before and after the home entry (%s)", (role) => {
  const allows = allowsFor(role);
  const before = staffMenu(role, allows).map((p) => p.path).sort();
  const g = groupedMenu(role, allows);
  const after = g.top.flatMap((p) => [p.path, ...(p.path === "/staff/rooms" ? p.members ?? [] : [])]).filter((p) => before.includes(p));
  expect([...new Set(after)].sort()).toEqual(before);
});
it("NV91-B negative control: a home entry with the operations page dropped (no member) is detected as unreachable", () => {
  const g = groupedMenu("owner");
  const broken = { ...g, top: g.top.map((p) => (p.path === "/staff/rooms" ? { ...p, members: undefined } : p)) };
  expect(reach(broken)).not.toContain("/staff/dashboard");
  expect(reach(g)).toContain("/staff/dashboard");
  const wrong = { ...g, top: g.top.map((p) => (p.path === "/staff/rooms" ? { ...p, members: ["/staff/rooms", "/staff/payments"] } : p)) };   // members that are not exactly the pair earn nothing
  expect(reach(wrong)).not.toContain("/staff/dashboard");
});
it("NV91-C an operations-only person (no units board) keeps the operations entry", () => {
  const a = indiv("/staff/dashboard");
  const top = groupedMenu("supervisor", a).top;
  expect(top.map((p) => p.path)).toContain("/staff/dashboard");
  expect(top.find((p) => p.path === "/staff/dashboard")!.members).toBeUndefined();
  expect(top.map((p) => p.path)).not.toContain("/staff/rooms");
});
it("NV91-D a units-only person gains nothing: no operations entry, no member", () => {
  const a = indiv("/staff/rooms");
  const g = groupedMenu("supervisor", a);
  expect(reach(g).filter((p) => p.startsWith("/staff/"))).toEqual(["/staff/rooms"]);
  expect(pageAllowed({ path: "/staff/dashboard" } as never, "supervisor", a)).toBe(false);
});
it("NV91-E individual override with both pages lists one home entry that carries the operations page; neither alone loses access", () => {
  const g = groupedMenu("supervisor", indiv("/staff/rooms", "/staff/dashboard"));
  expect(g.top.filter((p) => p.path === "/staff/rooms" || p.path === "/staff/dashboard").map((p) => p.path)).toEqual(["/staff/rooms"]);
  expect(reach(g)).toEqual(expect.arrayContaining(HOME_MEMBERS));
});
const tabsOf = (role: string, allows?: ReturnType<typeof indiv> | ReturnType<typeof allowsFor>, grouped = true) => {
  const top = orderTopForRole(role, grouped ? groupedMenu(role, allows).top : staffMenu(role, allows));
  const items = top.map((p) => ({ to: p.path, label: p.label, icon: p.icon, members: (p as { members?: string[] }).members }));
  return pickTabs(items, bottomTabPrefs(role), 4, (path) => { const pg = pageFor(path); return pg ? { label: pg.label, icon: pg.icon } : undefined; }).map((t) => t.to);
};
it.each(ROLES)("NV91-F bottom tabs are identical before and after the home entry (%s)", (role) => {
  expect(tabsOf(role, allowsFor(role), true)).toEqual(tabsOf(role, allowsFor(role), false));
});
it("NV91-G housekeeping keeps its operations tab, once, with rooms and housekeeping tabs", () => {
  const t = tabsOf("housekeeping", allowsFor("housekeeping"));
  expect(t).toEqual(expect.arrayContaining(["/staff/housekeeping", "/staff/rooms", "/staff/dashboard"]));
  expect(new Set(t).size).toBe(t.length);
  expect(t.length).toBe(tabsOf("housekeeping", allowsFor("housekeeping"), false).length);
});
it("NV91-H no leakage: a person without the operations page gets no operations tab; ops-only gets no rooms tab", () => {
  expect(tabsOf("housekeeping", indiv("/staff/housekeeping", "/staff/rooms"))).not.toContain("/staff/dashboard");
  expect(tabsOf("housekeeping", indiv("/staff/housekeeping", "/staff/dashboard"))).not.toContain("/staff/rooms");
  const t = tabsOf("supervisor", indiv("/staff/rooms", "/staff/dashboard"));
  expect(new Set(t).size).toBe(t.length);
});
it("NV91-I negative control: pickTabs with no host entry never invents a tab, and a duplicated preference yields one tab", () => {
  const icon = (() => null) as never;
  expect(pickTabs([{ to: "/staff/rooms", label: "x", icon }], ["/staff/rooms", "/staff/dashboard"], 4, () => ({ label: "ops", icon })).map((t) => t.to)).toEqual(["/staff/rooms"]);
  expect(pickTabs([{ to: "/staff/rooms", label: "x", icon, members: ["/staff/dashboard"] }], ["/staff/rooms", "/staff/rooms"], 4).map((t) => t.to)).toEqual(["/staff/rooms"]);
});
it.each(ROLES)("NV92 at most 12 top-level entries (%s)", (role) => {
  expect(topLevelCount(groupedMenu(role, allowsFor(role)))).toBeLessThanOrEqual(12);
});
it.each(ROLES)("NV93 every grouped page is one the role may open (%s)", (role) => {
  const allows = allowsFor(role);
  const g = groupedMenu(role, allows);
  for (const p of [...g.top, ...g.adminGroups.flatMap((x) => x.items)]) expect(pageAllowed(p, role, allows)).toBe(true);
});
it("NV94 the owner reaches the sensitive pages through the groups (purge is listed, not run)", () => {
  const g = groupedMenu("owner");
  const paths = g.adminGroups.flatMap((x) => x.items.map((p) => p.path));
  for (const p of ["/admin/data-purge", "/admin/backups", "/admin/roles", "/admin/audit-logs"]) expect(paths).toContain(p);
});
it("NV95 a role with no admin pages gets no «الإدارة» entry", () => {
  expect(groupedMenu("housekeeping", allowsFor("housekeeping")).adminGroups).toEqual([]);
});
