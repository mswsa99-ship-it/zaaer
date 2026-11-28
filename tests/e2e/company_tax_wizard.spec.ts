/** Company VAT number and P.O. box typed in the booking wizard itself (invented demo data only). */
import { test, expect, fillGuest } from "./fixtures";

async function toBookingTypeStep(page: import("@playwright/test").Page, twoUnits = false) {
  await page.goto("/#/staff/reservations/new", { waitUntil: "networkidle" });
  const roomSel = page.locator("select").filter({ has: page.locator("option:has-text('تخصيص لاحقًا')") });
  await expect.poll(() => roomSel.locator("option").count()).toBeGreaterThan(1);
  await roomSel.selectOption({ index: 1 });
  if (twoUnits) await page.getByRole("button", { name: "وحدة أخرى في نفس الحجز" }).click();
  await page.getByRole("button", { name: "التالي" }).click();
  await fillGuest(page, "ضيف شركة اختبار", "0501110088");
  await page.getByRole("button", { name: "التالي" }).click();
  await page.locator("select").filter({ has: page.locator("option:has-text('شركة')") }).first().selectOption("company");
  await page.locator("div:has(> label:has-text('اسم الشركة')) input").first().fill("شركة اختبار");
}

test("wizard: company VAT number and P.O. box are validated, saved with the booking and reopen in the Stay tab", async ({ page, loginAs }) => {
  await loginAs("owner");
  await toBookingTypeStep(page);
  await expect(page.getByTestId("new-company-vat")).toBeVisible();
  await expect(page.getByTestId("new-company-po-box")).toBeVisible();
  await page.getByTestId("new-company-po-box").fill("ص.ب 12");
  await expect(page.getByRole("button", { name: "إنشاء الحجز" })).toBeEnabled();    // free-text P.O. box is accepted
  await page.getByTestId("new-company-vat").fill("12345");
  await expect(page.getByRole("button", { name: "إنشاء الحجز" })).toBeDisabled();   // the VAT format is still enforced
  await page.screenshot({ path: "/tmp/proof/wizard-invalid.png" });
  await page.getByTestId("new-company-vat").fill("300000000000003");
  await page.getByTestId("new-company-po-box").fill("ص.ب 4321");
  await expect(page.getByRole("button", { name: "إنشاء الحجز" })).toBeEnabled();
  await page.screenshot({ path: "/tmp/proof/wizard-valid.png" });
  await page.getByRole("button", { name: "إنشاء الحجز" }).click();
  await page.waitForURL(/#\/staff\/reservations\/[0-9a-f-]+/, { timeout: 15_000 });
  await page.getByRole("button", { name: "الإقامة", exact: true }).click();
  await page.getByTestId("company-tax-open").click();
  await expect(page.getByTestId("company-vat")).toHaveValue("300000000000003");
  await expect(page.getByTestId("company-po-box")).toHaveValue("ص.ب 4321");
});

test("wizard: an individual booking shows neither field", async ({ page, loginAs }) => {
  await loginAs("owner");
  await page.goto("/#/staff/reservations/new", { waitUntil: "networkidle" });
  await expect(page.getByTestId("new-company-vat")).toHaveCount(0);
});

test("wizard: the manager sees the fields and the values are saved", async ({ page, loginAs }) => {
  await loginAs("manager");
  await toBookingTypeStep(page);
  await page.getByTestId("new-company-vat").fill("300000000000003");
  await page.getByTestId("new-company-po-box").fill("55");
  await page.getByRole("button", { name: "إنشاء الحجز" }).click();
  await page.waitForURL(/#\/staff\/reservations\/[0-9a-f-]+/, { timeout: 15_000 });
  await page.getByRole("button", { name: "الإقامة", exact: true }).click();
  await page.getByTestId("company-tax-open").click();
  await expect(page.getByTestId("company-po-box")).toHaveValue("55");
});

for (const role of ["supervisor", "finance", "housekeeping"] as const) {
  test(`wizard: ${role} does not get the fields (same gate as the Stay tab button)`, async ({ page, loginAs }) => {
    await loginAs(role);
    await page.goto("/#/staff/reservations/new", { waitUntil: "networkidle" });
    const typeSel = page.locator("select").filter({ has: page.locator("option:has-text('شركة')") }).first();
    if (await typeSel.count()) {
      const roomSel = page.locator("select").filter({ has: page.locator("option:has-text('تخصيص لاحقًا')") });
      await expect.poll(() => roomSel.locator("option").count()).toBeGreaterThan(1);
      await roomSel.selectOption({ index: 1 });
      await page.getByRole("button", { name: "التالي" }).click();
      await fillGuest(page, "ضيف شركة اختبار", "0501110088");
      await page.getByRole("button", { name: "التالي" }).click();
      await page.locator("select").filter({ has: page.locator("option:has-text('شركة')") }).first().selectOption("company");
      await expect(page.locator("div:has(> label:has-text('اسم الشركة')) input").first()).toBeVisible();
    }
    await expect(page.getByTestId("new-company-vat")).toHaveCount(0);
    await expect(page.getByTestId("new-company-po-box")).toHaveCount(0);
  });
}

test("wizard: a two-unit company booking saves the VAT number and P.O. box on BOTH reservations", async ({ page, loginAs }) => {
  await loginAs("owner");
  await toBookingTypeStep(page, true);
  await page.getByTestId("new-company-vat").fill("300000000000003");
  await page.getByTestId("new-company-po-box").fill("777");
  await page.getByRole("button", { name: /إنشاء 2 حجوزات/ }).click();
  await page.waitForURL(/#\/staff\/reservations\/[0-9a-f-]+/, { timeout: 15_000 });
  const group = page.getByTestId("group-panel");
  await expect(group.locator("tbody tr")).toHaveCount(2);
  const first = page.url();
  for (let i = 0; i < 2; i++) {
    if (i === 1) { await group.locator("tbody tr a").first().click(); await page.waitForURL((u) => u.toString() !== first, { timeout: 10_000 }); }   // the current unit has no link, so the one link is the other unit
    await page.getByRole("button", { name: "الإقامة", exact: true }).click();
    await page.getByTestId("company-tax-open").click();
    await expect(page.getByTestId("company-vat")).toHaveValue("300000000000003");
    await expect(page.getByTestId("company-po-box")).toHaveValue("777");
    await page.getByRole("button", { name: "إلغاء", exact: true }).click();
  }
  expect(page.url()).not.toBe(first);
});

test.describe("phone width", () => {
  test.use({ viewport: { width: 390, height: 844 } });
  test("wizard at 390px: both fields are reachable and the page does not scroll sideways", async ({ page, loginAs }) => {
    await loginAs("owner");
    await toBookingTypeStep(page);
    await page.getByTestId("new-company-po-box").scrollIntoViewIfNeeded();
    await page.getByTestId("new-company-vat").fill("300000000000003");
    await page.getByTestId("new-company-po-box").fill("4321");
    expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1)).toBe(true);
    await page.screenshot({ path: "/tmp/proof/wizard-390.png" });
  });
});

test("wizard: when saving the tax data fails for one unit, no second booking is made and the user is told what to do", async ({ page, loginAs }) => {
  await loginAs("owner");
  await toBookingTypeStep(page, true);
  await page.getByTestId("new-company-vat").fill("300000000000003");
  await page.getByTestId("new-company-po-box").fill("777");
  const log = await page.evaluate(() => {
    const w = window as unknown as { __log: string[]; __demoFail: (t: string) => string | undefined };
    w.__log = []; let sets = 0;
    w.__demoFail = (t: string) => { w.__log.push(t); if (t === "rpc:fn_staff_set_company_tax") { sets++; if (sets === 2) return "network down"; } return undefined; };
    return true;
  });
  expect(log).toBe(true);
  let nativeDialogs = 0;
  page.on("dialog", async (d) => { nativeDialogs++; await d.dismiss(); });   // the UI must never use a native dialog
  await page.getByRole("button", { name: /إنشاء 2 حجوزات/ }).click();
  await page.waitForURL(/#\/staff\/reservations\/[0-9a-f-]+/, { timeout: 15_000 });
  const notice = page.getByTestId("company-tax-save-failed");
  await expect(notice).toBeVisible();
  await expect(notice).toContainText("تم إنشاء الحجز");
  await expect(notice).toContainText("1 من 2");
  await expect(notice).toContainText("تبويب الإقامة");
  expect(nativeDialogs).toBe(0);
  await page.evaluate(() => { (window as unknown as { __demoFail?: unknown }).__demoFail = undefined; });
  const creates = await page.evaluate(() => (window as unknown as { __log: string[] }).__log.filter((t) => t === "rpc:fn_staff_create_reservation").length);
  expect(creates).toBe(1);                                                             // never created twice
  const group = page.getByTestId("group-panel");
  await expect(group.locator("tbody tr")).toHaveCount(2);                              // exactly the two units of the one booking
  await page.screenshot({ path: "/tmp/proof/wizard-partial-failure.png" });
  // recovery: the unit that failed has no values, and they can be added from its Stay tab
  const urls: string[] = [];
  const first = page.url();
  await group.locator("tbody tr a").first().click();
  await page.waitForURL((u) => u.toString() !== first);
  await page.getByRole("button", { name: "الإقامة", exact: true }).click();
  await page.getByTestId("company-tax-open").click();
  await expect(page.getByTestId("company-vat")).toHaveValue("");
  await page.getByTestId("company-vat").fill("300000000000003"); await page.getByTestId("company-po-box").fill("777");
  await page.getByRole("button", { name: "حفظ", exact: true }).click();
  await expect(page.getByRole("dialog")).toBeHidden();
  void urls;
});
