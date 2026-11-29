/** The reservation page groups its existing sections under the stages the progress strip names: a finished stage folds, the unfinished one stays open with its next step; nothing moves out of its gate. */
import { test, expect, openAllReservations } from "./fixtures";
const SHOT_DIR = process.env.E2E_SHOT_DIR ?? "test-results/screens"; // CI has no /downloads folder
for (const role of ["owner", "supervisor"] as const) {
  test(`RS1 ${role}: stage headings appear in order and every old section anchor is still there`, async ({ page, loginAs, go }) => {
    await loginAs(role); await go("/staff/reservations"); await openAllReservations(page);
    await page.locator("select").filter({ has: page.locator('option[value="confirmed"]') }).selectOption("confirmed");
    await page.locator("table tbody tr").first().getByRole("link", { name: "فتح" }).click();
    await page.waitForURL(/#\/staff\/reservations\/[0-9a-f-]+/);
    await expect(page.getByTestId("stay-stages")).toBeVisible();
    const keys = await page.locator('[data-testid^="res-stage-"]').evaluateAll((els) => els.map((e) => e.getAttribute("data-testid")));
    expect(keys.slice(0, 3)).toEqual(["res-stage-identity", "res-stage-payment", "res-stage-stay"]);
    for (const id of ["res-guests", "res-room", "res-stay", "res-ops"]) await expect(page.locator(`#${id}`)).toHaveCount(1);
    // the heading comes before the section it introduces
    const order = await page.evaluate(() => {
      const pos = (sel: string) => { const e = document.querySelector(sel); return e ? e.compareDocumentPosition(document.querySelector("#res-guests")!) : 0; };
      return pos('[data-testid="res-stage-identity"]') & Node.DOCUMENT_POSITION_FOLLOWING;
    });
    expect(order).toBeTruthy();
    if (role === "owner") await page.screenshot({ path: "test-results/rs1-owner.png", fullPage: false });
  });
}

async function openFirst(page: import("@playwright/test").Page, go: (p: string) => Promise<void>, status: string) {
  await go("/staff/reservations"); await openAllReservations(page);
  await page.locator("select").filter({ has: page.locator(`option[value="${status}"]`) }).selectOption(status);
  await page.locator("table tbody tr").first().getByRole("link", { name: "فتح" }).click();
  await page.waitForURL(/#\/staff\/reservations\/[0-9a-f-]+/);
}
test("RS2 the demo checked-in stay has a guest whose data is not complete: the identity stage is NOT folded and its warning is visible without any tap", async ({ page, loginAs, go }) => {
  await loginAs("owner"); await openFirst(page, go, "checked_in");
  await expect(page.getByTestId("stay-stages")).toBeVisible();
  // the fixture must really hold an incomplete guest, otherwise this test proves nothing
  const body = page.locator("#res-guests");
  const incomplete = await body.getByText("لم تُدخل البيانات").count() + await page.getByTestId("missing-guest").count();
  expect(incomplete).toBeGreaterThan(0);
  const head = page.getByTestId("res-stage-identity");
  await expect(head).toHaveAttribute("data-done", "0");
  await expect(head).toHaveAttribute("aria-expanded", "true");
  await expect(head).not.toContainText("مكتمل");
  // the progress strip must not tick the identity stage over the same missing data
  const strip = page.getByTestId("stay-stages").locator("li").nth(1);
  await expect(strip).toHaveAttribute("data-state", "warn");
  await expect(strip).toContainText("ناقصة");
  await expect(body.getByText(/الحالة:/).first()).toBeVisible();
  await expect(page.locator("#res-stay")).toBeVisible();
  await page.screenshot({ path: `${SHOT_DIR}/reservation-identity-missing-open.png` });
});
test("RS3 a confirmed stay with no unit keeps the group of its next step open and the strip jump opens a folded group", async ({ page, loginAs, go }) => {
  await loginAs("owner"); await openFirst(page, go, "confirmed");
  await expect(page.getByTestId("res-group-payment")).toBeVisible();   // the next step (a unit) lives there while unfinished
  await page.getByTestId("res-stage-payment").click();
  await expect(page.getByTestId("res-group-payment")).toBeHidden();
  await page.getByRole("button", { name: /اختيار وحدة/ }).click();      // the next-step button jumps to the section: it unfolds it first
  await expect(page.getByTestId("res-group-payment")).toBeVisible();
});
test("RS4 a role that does not see money: the money stage is never called complete and stays open with neutral wording", async ({ page, loginAs, go }) => {
  await loginAs("housekeeping"); await openFirst(page, go, "checked_in");
  await expect(page.getByTestId("stay-stages")).toBeVisible();
  const pay = page.getByTestId("res-stage-payment");
  await expect(pay).toBeVisible();
  await expect(pay).toHaveAttribute("data-done", "0");
  await expect(pay).not.toContainText("مكتمل");
  await expect(pay).toContainText("الصلاحية المالية");
  await page.screenshot({ path: `${SHOT_DIR}/reservation-nomoney-payment-open.png` });
  // the guest rows are not readable for this role: an empty list is not "guest not entered", so no missing-guest warning is invented
  await expect(page.getByTestId("missing-guest")).toHaveCount(0);
  await expect(page.getByTestId("res-stage-identity")).toHaveAttribute("data-done", "0");
  await expect(page.getByText("لم تُسجّل بيانات النزلاء بعد.")).toHaveCount(0);
  await expect(page.getByText("بيانات النزلاء غير معروضة لدورك.")).toBeVisible();
  const strip = page.getByTestId("stay-stages").locator("li").nth(1);
  await expect(strip).toHaveAttribute("data-state", "unknown");
  await expect(strip).not.toContainText("ناقصة");
  await expect(page.getByText(/مساران: يدخل النزيل/)).toHaveCount(0);   // the intake guidance is not shown to a role that cannot see the guests
});

test("RS5 an individual-mode housekeeping account with the canonical reservations grant READS the guests (0113): its real missing-guest warning is shown, not the neutral text", async ({ page, loginAs, go }) => {
  await page.addInitScript(() => sessionStorage.setItem("zaaer_demo_page_access", JSON.stringify({ pages: { "/staff/reservations": { view: true }, "/staff/dashboard": { view: true } } })));
  await loginAs("housekeeping"); await openFirst(page, go, "checked_in");
  await expect(page.getByTestId("stay-stages")).toBeVisible();
  await expect(page.getByText("بيانات النزلاء غير معروضة لدورك.")).toHaveCount(0);
  await expect(page.getByTestId("missing-guest").or(page.getByText(/الحالة:/).first()).first()).toBeVisible();
  await expect(page.getByTestId("stay-stages").locator("li").nth(1)).not.toHaveAttribute("data-state", "unknown");
});
