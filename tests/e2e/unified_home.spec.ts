/** Unified home: the role's «ينتظرك الآن» board sits on the units page; the old operations-centre route still shows the full page. */
import { test, expect } from "./fixtures";
const SHOT_DIR = process.env.E2E_SHOT_DIR ?? "test-results/screens"; // CI has no /downloads folder
for (const role of ["owner", "manager", "supervisor", "finance", "housekeeping"] as const) {
  test(`UH1 ${role}: the units page carries the role's board, the units board stays, /staff/dashboard is the full page`, async ({ page, loginAs, go }) => {
    await loginAs(role); await go("/staff/rooms");
    await expect(page.getByTestId("ops-center-embedded")).toBeVisible();
    await expect(page.getByRole("heading", { level: 1, name: "لوحة الوحدات" })).toBeVisible();
    await expect(page.getByTestId("ops-center-full")).toBeVisible();
    await go("/staff/dashboard");
    await expect(page.getByTestId("ops-center-embedded")).toHaveCount(0);
    await expect(page.getByRole("heading", { name: "مركز العمليات" }).first()).toBeVisible();
  });
}
test("UH2 the calendar view does not carry the board; the full link opens the old page", async ({ page, loginAs, go }) => {
  await loginAs("supervisor"); await go("/staff/rooms?view=calendar");
  await expect(page.getByTestId("ops-center-embedded")).toHaveCount(0);
  await go("/staff/rooms"); await page.getByTestId("ops-center-full").click();
  await expect(page).toHaveURL(/#\/staff\/dashboard/);
});
test("UH3 the units summary comes before the board, and at 390 the whole summary strip is inside the first screen", async ({ page, loginAs, go }) => {
  await page.setViewportSize({ width: 390, height: 844 });
  await loginAs("owner"); await go("/staff/rooms");
  const strip = await page.getByTestId("occupancy-strip").boundingBox();
  const board = await page.getByTestId("ops-center-embedded").boundingBox();
  expect(strip && board && strip.y < board.y).toBe(true);
  expect(strip && strip.y + strip.height < 844).toBe(true);
  await page.screenshot({ path: "test-results/uh3-390.png" });
});
test("UH4 the evidence-based smart alerts stay on the unified home, compact, with a way to the full briefing", async ({ page, loginAs, go }) => {
  await loginAs("owner"); await go("/staff/rooms");
  const b = page.getByTestId("briefing-compact");
  await expect(b).toBeVisible();
  expect(await b.locator("li").count()).toBeLessThanOrEqual(3);
  await page.getByTestId("briefing-compact-more").click();
  await expect(page).toHaveURL(/#\/staff\/dashboard/);
  await expect(page.getByTestId("briefing-areas")).toBeVisible();
});
test("UH5 the arrivals rows on the home are capped at two with a link to all", async ({ page, loginAs, go }) => {
  await loginAs("supervisor"); await go("/staff/rooms");
  expect(await page.getByTestId("shift-rows").locator("li").count()).toBeLessThanOrEqual(2);
});
test("UH6 a desktop theme toggle is reachable at 1366, flips the theme and keeps it after reload", async ({ page, loginAs, go }) => {
  await page.setViewportSize({ width: 1366, height: 800 });
  await loginAs("owner"); await go("/staff/rooms");
  const t = page.getByTestId("theme-toggle-desktop");
  await expect(t).toBeVisible();
  const before = await page.evaluate(() => document.documentElement.getAttribute("data-theme") ?? document.documentElement.className);
  await t.click();
  const after = await page.evaluate(() => document.documentElement.getAttribute("data-theme") ?? document.documentElement.className);
  expect(after).not.toBe(before);
  await page.reload({ waitUntil: "networkidle" });
  expect(await page.evaluate(() => document.documentElement.getAttribute("data-theme") ?? document.documentElement.className)).toBe(after);
  await page.screenshot({ path: "test-results/uh6-1366-dark.png" });
});
test("UH7 an old reading shows a visible caveat on the compact alerts, and the full-evidence link stays", async ({ page, loginAs, go }) => {
  await loginAs("owner");
  await page.evaluate(() => sessionStorage.setItem("zaaer_demo_briefing_age_ms", String(3 * 24 * 3600 * 1000)));
  await go("/staff/rooms"); await page.reload({ waitUntil: "networkidle" });
  await expect(page.getByTestId("briefing-compact-caveat")).toContainText("قراءة غير محدّثة");
  await expect(page.getByTestId("briefing-compact-caveat")).not.toContainText("غير متاح");   // old is not missing
  await expect(page.getByTestId("briefing-compact-more")).toBeVisible();
  await page.setViewportSize({ width: 390, height: 844 });
  await page.getByTestId("briefing-compact").scrollIntoViewIfNeeded();
  await page.screenshot({ path: `${SHOT_DIR}/home-briefing-stale-390.png` });
});
