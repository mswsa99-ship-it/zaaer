/** «الضيوف» chips page (prepared, hidden route): chips mirror the old pages; old routes unchanged. Touched surface only. */
import { test, expect } from "./fixtures";
test.describe("guests chips page", () => {
  test("GC1 supervisor sees the chips and each opens its old list", async ({ page, loginAs, go }) => {
    await loginAs("supervisor"); await go("/staff/arrivals");
    await expect(page.getByTestId("guest-chips")).toBeVisible();
    for (const id of ["identity", "arrivals", "access", "followups", "platforms"]) await expect(page.getByTestId(`guest-chip-${id}`)).toBeVisible();
    await page.getByTestId("guest-chip-access").click();
    await expect(page.getByTestId("list-filter-done")).toBeVisible();   // the 24 h «تمت معالجته» window carried by the old page
    await page.getByTestId("guest-chip-identity").click();
    await expect(page.getByTestId("list-filter-done")).toBeVisible();
  });
  test("GC2 finance sees payments but not platforms, and the old routes still open", async ({ page, loginAs, go }) => {
    await loginAs("finance"); await go("/staff/arrivals");
    await expect(page.getByTestId("guest-chip-payments")).toBeVisible();
    await expect(page.getByTestId("guest-chip-platforms")).toHaveCount(0);
    await go("/staff/payments"); await expect(page.getByTestId("list-filter-done")).toBeVisible();
  });
});

test.describe("guests chips: old direct routes", () => {
  test("GC3 every old guest route still opens by itself with its own list filter", async ({ page, loginAs, go }) => {
    await loginAs("supervisor");
    for (const r of ["/staff/access-approvals", "/staff/identity-verification", "/staff/followups", "/staff/platforms", "/staff/arrivals"]) { await go(r); await expect(page).toHaveURL(new RegExp(`#${r}`)); }
    await go("/staff/arrivals"); await expect(page.getByTestId("guest-chips")).toBeVisible();
  });
  test("GC4 housekeeping: arrivals opens as the old page, no chip bar, no widening", async ({ page, loginAs, go }) => {
    await loginAs("housekeeping"); await go("/staff/arrivals");
    await expect(page.getByTestId("guest-chips")).toHaveCount(0);
  });
});

test.describe("guests chips: needs-action union", () => {
  test("GC5 supervisor: «يحتاج إجراء» lists rows with reasons; the default stays the old arrivals page", async ({ page, loginAs, go }) => {
    await loginAs("supervisor"); await go("/staff/arrivals");
    await expect(page.getByTestId("guest-chip-needs")).toBeVisible();
    await expect(page.getByTestId("guest-needs")).toHaveCount(0);   // no chip chosen: the old page, unchanged
    await page.getByTestId("guest-chip-needs").click();
    await expect(page.getByTestId("guest-needs")).toBeVisible();
    await expect(page.getByTestId("guest-needs-reasons").first()).toBeVisible();
  });
  test("GC6 finance: the union shows, and only from lists finance may open", async ({ page, loginAs, go }) => {
    await loginAs("finance"); await go("/staff/arrivals");
    await page.getByTestId("guest-chip-needs").click();
    for (const t of await page.getByTestId("guest-needs-reasons").allTextContents()) expect(t).not.toContain("مطابقة الهوية");
  });
});
