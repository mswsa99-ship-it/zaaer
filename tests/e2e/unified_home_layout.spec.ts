/** Unified home layout (units board + the role's operations board on one page). Direct-navigation tests, desktop + phone. */
import { test, expect } from "./fixtures";

test("UL1 1366: the unit cards and the operations column are both on the first screen (two columns)", async ({ page, loginAs, go }) => {
  await page.setViewportSize({ width: 1366, height: 900 });
  await loginAs("owner"); await go("/staff/rooms");
  const units = page.getByTestId("home-units"); const ops = page.getByTestId("home-ops");
  await expect(units).toBeVisible(); await expect(ops).toBeVisible();
  const card = await page.getByTestId("unit-card").first().boundingBox();
  const o = await ops.boundingBox(); const u = await units.boundingBox();
  expect(card!.y + 80).toBeLessThan(900);                       // a unit card starts inside the first screen
  expect(o!.y).toBeLessThan(900);                               // so does the operations column
  expect(Math.abs(o!.x - u!.x)).toBeGreaterThan(200);            // side by side, not stacked
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true);
});

test("UL2 390: the role's actions come first, then the first 4 units, then the lighter alerts; one tap shows all units, nothing is lost", async ({ page, loginAs, go }) => {
  await page.setViewportSize({ width: 390, height: 844 });
  await loginAs("supervisor"); await go("/staff/rooms");
  const cards = page.getByTestId("unit-card");
  const total = await cards.count();
  expect(total).toBeGreaterThan(4);
  let visible = 0; for (let i = 0; i < total; i++) if (await cards.nth(i).isVisible()) visible++;
  expect(visible).toBe(4);
  const actions = await page.getByTestId("ops-actions").boundingBox(); const alerts = await page.getByTestId("ops-alerts").boundingBox();
  const firstCard = await cards.first().boundingBox();
  expect(actions!.y).toBeLessThan(firstCard!.y);          // approvals / check-ins / follow-ups are not buried after the cards
  expect(firstCard!.y).toBeLessThan(alerts!.y);           // units before the lighter alert detail
  await page.getByTestId("units-show-all").click();
  for (let i = 0; i < total; i++) await expect(cards.nth(i)).toBeVisible();
  await expect(page.getByTestId("units-show-all")).toHaveCount(0);
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true);
});

test("UL3 every briefing line stays (money, timing, evidence): the home repeats nothing away, counts equal the lines kept", async ({ page, loginAs, go }) => {
  await page.setViewportSize({ width: 1366, height: 900 });
  await loginAs("owner"); await go("/staff/rooms");
  const box = page.getByTestId("briefing-compact");
  await expect(box).toBeVisible();
  await expect(page.getByTestId("briefing-compact-covered")).toHaveCount(0);
  const m = (await box.innerText()).match(/(\d+) تحتاج انتباه/);
  const lines = await box.locator("li").count();
  expect(Number(m![1])).toBeGreaterThanOrEqual(lines);   // up to 3 lines shown, the rest one tap away via the link, never dropped
  await expect(page.getByTestId("briefing-compact-more")).toBeVisible();
});

for (const role of ["owner", "supervisor", "housekeeping"] as const) {
  test(`UL4 ${role}: one home entry in the menu; /staff/dashboard still opens and keeps it highlighted`, async ({ page, loginAs, go }) => {
    await page.setViewportSize({ width: 1366, height: 900 });
    await loginAs(role); await go("/staff/rooms");
    const side = page.locator("aside nav, nav").filter({ hasText: "لوحة الوحدات" }).first();
    await expect(side.getByRole("link", { name: "لوحة الوحدات" })).toHaveCount(1);
    await expect(page.getByRole("link", { name: "لوحة العمليات", exact: true })).toHaveCount(0);
    await go("/staff/dashboard");
    await expect(page.getByTestId("ops-center-embedded")).toHaveCount(0);   // the full page, not the embedded board
    await expect(page.getByRole("heading", { name: "مركز العمليات" }).first()).toBeVisible();
    await expect(page.getByRole("link", { name: "لوحة الوحدات" }).first()).toHaveClass(/bg-brand-50/);
  });
}

/** Individual page access (demo test-support override): the home entry follows the person's own grants, never the role's. */
const as = (pages: Record<string, { view: boolean }>) => (page: import("@playwright/test").Page) => page.addInitScript((p) => sessionStorage.setItem("zaaer_demo_page_access", JSON.stringify({ pages: p })), pages);
const nav = (page: import("@playwright/test").Page, href: string) => page.locator(`nav:not([data-testid="bottom-tabs"]) a[href="#${href}"], nav:not([data-testid="bottom-tabs"]) a[href="${href}"]`).count();
test("UL5a individual: rooms + dashboard grants -> one home entry, the board embeds, /staff/dashboard opens", async ({ page, loginAs, go }) => {
  await as({ "/staff/rooms": { view: true }, "/staff/dashboard": { view: true } })(page); await page.setViewportSize({ width: 1366, height: 900 });
  await loginAs("supervisor"); await go("/staff/rooms");
  await expect(page.getByTestId("home-ops")).toBeVisible();
  expect(await nav(page, "/staff/dashboard")).toBe(0);
  await go("/staff/dashboard"); await expect(page.getByRole("heading", { name: "مركز العمليات" })).toBeVisible();
  expect(page.url()).toContain("/staff/dashboard");
});
test("UL5b individual: dashboard only -> the operations entry stays, no units entry", async ({ page, loginAs, go }) => {
  await as({ "/staff/dashboard": { view: true } })(page); await page.setViewportSize({ width: 1366, height: 900 });
  await loginAs("supervisor"); await go("/staff/dashboard");
  expect(page.url()).toContain("/staff/dashboard");
  expect(await nav(page, "/staff/dashboard")).toBeGreaterThan(0);
  expect(await nav(page, "/staff/rooms")).toBe(0);
});
test("UL5c individual: rooms only -> the units open, the operations page does not", async ({ page, loginAs, go }) => {
  await as({ "/staff/rooms": { view: true } })(page); await page.setViewportSize({ width: 1366, height: 900 });
  await loginAs("supervisor"); await go("/staff/rooms");
  await expect(page.getByTestId("unit-card").first()).toBeVisible();
  expect(await nav(page, "/staff/dashboard")).toBe(0);
  await go("/staff/dashboard"); await page.waitForTimeout(500); await expect(page.getByRole("heading", { name: "مركز العمليات" })).toHaveCount(0); await expect(page.getByTestId("shift-board")).toHaveCount(0); console.log("UL5c body:", (await page.locator("main").innerText()).slice(0, 120));
});

test("UL6 housekeeping at 390: the bottom bar keeps «العمليات» next to the units and the room service tab, once", async ({ page, loginAs, go }) => {
  await page.setViewportSize({ width: 390, height: 844 });
  await loginAs("housekeeping"); await go("/staff/rooms");
  const bar = page.getByTestId("bottom-tabs");
  await expect(bar.getByRole("link", { name: "العمليات" })).toHaveCount(1);
  await expect(bar.getByRole("link", { name: "الوحدات" })).toHaveCount(1);
  await bar.getByRole("link", { name: "العمليات" }).click();
  await expect(page.getByRole("heading", { name: "مركز العمليات" })).toBeVisible();
});
