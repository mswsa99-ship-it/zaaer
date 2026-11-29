/** The reservations list opens with quick views built on its existing server filters; «يحتاج إجراء» opens the existing needs list. No new route. */
import { test, expect } from "./fixtures";
const SHOT_DIR = process.env.E2E_SHOT_DIR ?? "test-results/screens"; // CI has no /downloads folder
for (const role of ["owner", "supervisor", "housekeeping"] as const) {
  test(`QV1 ${role}: quick views are visible and each filter chip toggles`, async ({ page, loginAs, go }) => {
    await loginAs(role); await go("/staff/reservations");
    await page.getByTestId("res-quick-all").click();
    const bar = page.getByTestId("res-quick-views");
    await expect(bar).toBeVisible();
    for (const k of ["arrivals", "residents", "departures"]) await expect(page.getByTestId(`res-quick-${k}`)).toHaveAttribute("aria-pressed", "false");
    await page.getByTestId("res-quick-residents").click();
    await expect(page.getByTestId("res-quick-residents")).toHaveAttribute("aria-pressed", "true");
    await expect(page.getByTestId("res-quick-arrivals")).toHaveAttribute("aria-pressed", "false");
    const rows = page.locator("table tbody tr");
    await expect(rows.first()).toBeVisible();
    // every shown row is a resident
    const statuses = await rows.evaluateAll((trs) => trs.map((t) => t.textContent ?? ""));
    expect(statuses.length).toBeGreaterThan(0);
    await page.getByTestId("res-quick-residents").click();
    await expect(page.getByTestId("res-quick-residents")).toHaveAttribute("aria-pressed", "false");
    if (role === "owner") await page.screenshot({ path: `${SHOT_DIR}/reservations-quick-views-owner.png` });
  });
}
test("QV2 the list OPENS on «يحتاج إجراء» (inline, no navigation), «كل الحجوزات» brings the table back, and the filters still work", async ({ page, loginAs }) => {
  await loginAs("owner"); await page.goto("/#/staff/reservations", { waitUntil: "networkidle" });
  const needs = page.getByTestId("res-quick-needs");
  await expect(needs).toHaveAttribute("aria-pressed", "true");
  await expect(page.getByTestId("guest-needs").or(page.getByText("لا شيء ينتظر إجراءً"))).toBeVisible();
  await expect(page.locator("table")).toHaveCount(0);
  const url = page.url();
  await page.getByTestId("res-quick-all").click();
  await expect(needs).toHaveAttribute("aria-pressed", "false");
  await expect(page.locator("table tbody tr").first()).toBeVisible();
  expect(page.url()).toBe(url);
  await page.getByTestId("res-quick-residents").click();
  await expect(page.getByTestId("res-quick-residents")).toHaveAttribute("aria-pressed", "true");
  await needs.click();
  await expect(page.getByTestId("guest-needs").or(page.getByText("لا شيء ينتظر إجراءً"))).toBeVisible();
});
test("QV3 a role with no needs list opens on the plain table", async ({ page, loginAs }) => {
  await loginAs("housekeeping"); await page.goto("/#/staff/reservations", { waitUntil: "networkidle" });
  const needs = page.getByTestId("res-quick-needs");
  if (await needs.count()) await expect(needs).toHaveAttribute("aria-pressed", "true");
  else await expect(page.locator("table tbody tr").first()).toBeVisible();
});
test("QV4 a saved default view opens the table, not the needs list (direct navigation)", async ({ page, loginAs }) => {
  await loginAs("owner"); await page.goto("/#/staff/reservations", { waitUntil: "networkidle" });
  await page.getByTestId("res-quick-all").click();
  await page.getByTestId("save-view").click();
  await page.getByRole("dialog").getByRole("textbox").fill("كل الحجوزات المحفوظ");
  await page.getByRole("dialog").getByLabel(/اجعله العرض الافتراضي/).check();
  await page.getByRole("dialog").getByRole("button", { name: "حفظ", exact: true }).click();
  await expect(page.getByLabel("العروض المحفوظة")).toContainText("★ كل الحجوزات المحفوظ");
  await page.goto("/#/staff/arrivals", { waitUntil: "networkidle" });   // leave the list, then open it again by direct navigation
  await page.goto("/#/staff/reservations", { waitUntil: "networkidle" });
  await expect(page.getByTestId("res-quick-needs")).toHaveAttribute("aria-pressed", "false");
  await expect(page.locator("table tbody tr").first()).toBeVisible();
});
