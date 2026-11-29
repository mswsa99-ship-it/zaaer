/** Finance workspaces (grouping of the old tabs; routes and gates unchanged). Touched surface only. */
import { test, expect } from "./fixtures";
test.describe("finance workspaces", () => {
  test("FW1 finance role: four workspaces, members as sub-tabs, old routes open", async ({ page, loginAs, go }) => {
    await loginAs("finance"); await go("/staff/payments");
    await expect(page.getByTestId("finance-workspaces")).toBeVisible();
    for (const id of ["collect", "eod", "cash", "books"]) await expect(page.getByTestId(`finance-space-${id}`)).toBeVisible();
    await expect(page.getByTestId("finance-space-review")).toHaveCount(0);
    await expect(page.getByTestId("finance-subtabs").getByRole("link", { name: "المدفوعات" })).toBeVisible();
    await page.getByTestId("finance-space-eod").click();
    await expect(page).toHaveURL(/#\/staff\/day-summary/);
    await expect(page.getByTestId("finance-subtabs").getByRole("link", { name: "إقفال اليوم" })).toBeVisible();
    await go("/staff/ledger"); await expect(page.getByTestId("finance-subtabs")).toBeVisible();
  });
  test("FW2 the owner has the review workspace; platforms is in the guest centre, not finance", async ({ page, loginAs, go }) => {
    await loginAs("owner"); await go("/staff/payments");
    await expect(page.getByTestId("finance-space-review")).toBeVisible();
    await expect(page.getByTestId("finance-workspaces").getByRole("link", { name: "منصات" })).toHaveCount(0);
    await go("/staff/platforms"); await expect(page.getByTestId("hub-tabs").getByRole("link", { name: "منصات" })).toBeVisible();
  });
});
