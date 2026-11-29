/**
 * Plan 4.10: a minus typed into an amount or quantity field is said out loud at once, never dropped silently,
 * and the fields that are allowed to be negative (a counted opening / closing difference, a ledger adjustment) keep working.
 */
import { test, expect } from "./fixtures";

test.describe("negative values (plan 4.10)", () => {
  test("NV01 a typed negative stays visible, is refused out loud, blocks the save, keeps the saved value, and clears when corrected", async ({ page, loginAs }, info) => {
    await loginAs("owner");
    await page.goto("/#/admin/room-categories", { waitUntil: "networkidle" });
    await page.getByRole("button", { name: "نوع جديد" }).click();
    const dlg = page.getByRole("dialog");
    const name = "نوع اختبار السالب " + info.project.name;
    await dlg.getByLabel("الاسم العربي (مطلوب)").fill(name);
    await dlg.getByLabel("السعر الأساسي لليلة (إلزامي)").fill("300");
    const cap = dlg.locator("div:has(> label:has-text('السعة الأساسية')) input").first();
    await cap.fill("-3");
    await expect(cap).toHaveValue("-3");                                   // what was typed stays, nothing is converted to 3
    await expect(dlg.getByTestId("number-negative")).toContainText("السالبة");
    await page.screenshot({ path: `test-results/nv01-${info.project.name}.png` });
    await dlg.getByRole("button", { name: "حفظ", exact: true }).click();    // the save is blocked, with a message
    await expect(dlg.getByText("أحد المبالغ المكتوبة غير صالح")).toBeVisible();
    await expect(dlg).toBeVisible();
    await expect(page.getByText(name)).toHaveCount(0);                     // nothing was saved
    await cap.fill("3");                                                   // the correction clears the message at once
    await expect(dlg.getByTestId("number-negative")).toHaveCount(0);
    await expect(cap).toHaveValue("3");
    await expect(dlg.getByText("أحد المبالغ المكتوبة غير صالح")).toHaveCount(0);   // the blocked-save message goes with the fix
    await page.screenshot({ path: `test-results/nv01-corrected-${info.project.name}.png` });
    await dlg.getByRole("button", { name: "حفظ", exact: true }).click();
    await expect(dlg).toBeHidden();
    await expect(page.getByText(name)).toBeVisible();                      // and now it saves
  });

  test("NV02 a pasted negative is refused out loud, a pasted decimal is kept", async ({ page, loginAs }) => {
    await loginAs("owner");
    await page.goto("/#/admin/branches", { waitUntil: "networkidle" });
    await page.getByRole("button", { name: /^تعديل / }).first().click();
    const dec = page.getByLabel(/^أقصى خصم للمشرف/).first();
    await dec.fill("-2.5");
    await expect(page.getByTestId("number-negative").first()).toBeVisible();
    await expect(dec).toHaveValue("-2.5");                                    // kept as typed, not converted
    await dec.fill("7.25");
    await expect(dec).toHaveValue("7.25");
  });

  test("NV03 a page that saves without a form (guest journey) refuses to save while a negative is on screen, then saves after the correction", async ({ page, loginAs }) => {
    await loginAs("owner");
    await page.goto("/#/admin/journey", { waitUntil: "networkidle" });
    const buf = page.locator("div:has(> label:has-text('وقت التنظيف قبل الضيف التالي')) input").first();
    await buf.fill("-5");
    await expect(page.getByTestId("number-negative").first()).toBeVisible();
    await page.getByTestId("journey-save").click();
    await expect(page.getByText("أحد المبالغ المكتوبة غير صالح")).toBeVisible();   // blocked with a message
    await expect(page.locator('p[role="status"]')).toHaveCount(0);                          // no "saved" notice: nothing was written
    await buf.fill("15");
    await expect(page.getByTestId("number-negative")).toHaveCount(0);
    await page.getByTestId("journey-save").click();
    await expect(page.locator('p[role="status"]').first()).toBeVisible();   // the corrected value saves
  });
});
