/** Day summary and POS settlement accept one day (one tap + OK) or from-to (two taps + OK). The settlement itself stays one day. Invented demo data only. */
import { test, expect } from "./fixtures";

async function pickRange(page: import("@playwright/test").Page, name: RegExp, a: number, b: number | null) {
  await page.getByRole("button", { name }).first().click();
  const days = page.locator("[data-day]:not([disabled])");
  // the picker opens on the current month and only allows days up to today: in the first days of a month there are not enough
  // enabled days, so go back one month (every day there is enabled) instead of assuming the month is already long enough
  const need = Math.max(a, b ?? 0) + 1;
  if ((await days.count()) < need) await page.getByRole("dialog").getByRole("button", { name: "الشهر السابق" }).click();
  await days.nth(a).click();
  if (b != null) await days.nth(b).click();
  await page.getByRole("button", { name: "موافق" }).click();
}

test.describe("period on day summary and POS settlement", () => {
  test("RNG1 day summary: one day, then two dates, shows the period and keeps the scope", async ({ page, loginAs }) => {
    await loginAs("owner");
    await page.goto("/#/staff/day-summary", { waitUntil: "networkidle" });
    await expect(page.getByTestId("date-range-value").first()).toHaveText(/^\d{4}-\d{2}-\d{2}$/);
    await pickRange(page, /اليوم أو الفترة/, 2, 6);
    await expect(page.getByTestId("date-range-value").first()).toContainText(/\d{4}-\d{2}-\d{2}.*\d{4}-\d{2}-\d{2}/);
    await expect(page.getByText(/لا سندات في هذه الفترة|ما قبضه/).first()).toBeVisible();
    await page.screenshot({ path: "/tmp/proof/rng1-day-summary.png" });
  });

  for (const role of ["supervisor", "finance"] as const) {
    test(`RNG2 ${role}: day summary takes a period too (no error banner)`, async ({ page, loginAs }) => {
      await loginAs(role);
      await page.goto("/#/staff/day-summary", { waitUntil: "networkidle" });
      await pickRange(page, /اليوم أو الفترة/, 1, 5);
      await expect(page.getByRole("alert")).toHaveCount(0);
    });
  }

  test("RNG3 POS settlement: a period lists each day read-only; «تسوية هذا اليوم» returns to the one-day settlement form", async ({ page, loginAs }) => {
    await loginAs("owner");
    await page.goto("/#/staff/pos-settlement", { waitUntil: "networkidle" });
    await expect(page.getByTestId("pos-range")).toHaveCount(0);
    await pickRange(page, /اليوم أو الفترة/, 2, 5);
    const overview = page.getByTestId("pos-range");
    await expect(overview).toBeVisible();
    await expect(page.getByTestId("pos-range-day").first()).toBeVisible();   // sparse: only days with vouchers or a saved settlement
    await expect(overview.getByText("عرض للقراءة فقط")).toBeVisible();
    await expect(page.getByRole("button", { name: /حفظ|تسوية الشبكة/ }).filter({ hasText: /^حفظ/ })).toHaveCount(0);
    await page.screenshot({ path: "/tmp/proof/rng3-pos-range.png" });
    await page.getByRole("button", { name: "تسوية هذا اليوم" }).first().click();
    await expect(page.getByTestId("pos-range")).toHaveCount(0);
    await expect(page.getByTestId("date-range-value").first()).toHaveText(/^\d{4}-\d{2}-\d{2}$/);
  });
});

test.describe("centre tab strip", () => {
  test("RNG4 phone: the open finance tab is inside the visible area on entry (owner); a scrolling centre strip centres its open tab", async ({ page, loginAs }) => {
    await page.setViewportSize({ width: 390, height: 800 });
    await loginAs("owner");
    // finance now wraps its tabs in workspaces (approved grouping): the open tab is a sub-tab link that must sit inside the viewport
    for (const path of ["/staff/day-summary", "/staff/accounts", "/staff/ledger"]) {
      await page.goto(`/#${path}`, { waitUntil: "networkidle" });
      const tab = page.getByTestId("finance-subtabs").locator('[aria-current="page"]');
      await expect(tab).toBeVisible();
      const t = await tab.boundingBox();
      expect(!!t && t.x >= 0 && t.x + t.width <= 390 + 1).toBe(true);
    }
    // the centres that still use the scrolling strip keep the open tab inside it
    for (const path of ["/staff/platforms", "/staff/followups"]) {
      await page.goto(`/#${path}`, { waitUntil: "networkidle" });
      const strip = page.getByTestId("hub-tabs");
      const tab = strip.locator('[aria-current="page"]');
      await expect(tab).toBeVisible();
      await expect.poll(async () => { const s = await strip.boundingBox(); const t = await tab.boundingBox(); return !!s && !!t && t.x >= s.x - 1 && t.x + t.width <= s.x + s.width + 1; }).toBe(true);
    }
    await page.screenshot({ path: "/tmp/proof/rng4-tab-in-view.png" });
  });
});

test.describe("grouped navigation (Review in Finance, Codes and Reports in Room Service)", () => {
  // readiness: the (lazy) page has rendered its strip before the tab names are read
  const tabNames = async (page: import("@playwright/test").Page) => { await expect(page.getByTestId("hub-tabs").locator("a").first()).toBeVisible(); return (await page.getByTestId("hub-tabs").locator("a").allInnerTexts()).map((t) => t.trim()); };
  test("RNG6 owner: Finance workspaces carry Review and the old finance tabs; old deep links still open; Room Service strip has Codes and Reports", async ({ page, loginAs }) => {
    await loginAs("owner");
    await page.goto("/#/staff/day-close", { waitUntil: "networkidle" });
    const subs = page.getByTestId("finance-subtabs");
    await expect(subs.getByRole("link", { name: "إقفال اليوم" })).toBeVisible();
    await expect(subs.locator('[aria-current="page"]')).toHaveText(/إقفال اليوم/);
    await expect(page.getByTestId("finance-space-collect")).toBeVisible();   // المدفوعات sits in the collect workspace
    await expect(page.getByTestId("finance-space-review")).toBeVisible();
    await page.goto("/#/staff/codes", { waitUntil: "networkidle" });
    await expect.poll(() => tabNames(page)).toEqual(expect.arrayContaining(["الرموز", "البلاغات"]));   // a hash change keeps the old strip until the lazy page arrives
    await page.goto("/#/staff/tickets", { waitUntil: "networkidle" });
    await expect(page.getByTestId("hub-tabs").locator('[aria-current="page"]')).toHaveText(/البلاغات/);
  });
  test("RNG7 housekeeping: Room Service strip only; no finance tab and finance deep links stay closed", async ({ page, loginAs }) => {
    await loginAs("housekeeping");
    await page.goto("/#/staff/housekeeping", { waitUntil: "networkidle" });
    const names = await tabNames(page);
    expect(names).toEqual(expect.arrayContaining(["الرموز", "البلاغات"]));
    expect(names.join("|")).not.toMatch(/المدفوعات|إقفال اليوم|مطابقة المنصات/);
    await page.goto("/#/staff/day-close", { waitUntil: "networkidle" });
    await expect(page.getByTestId("hub-tabs").getByText("إقفال اليوم")).toHaveCount(0);
  });
  test("RNG8 finance: no platforms tab, no codes tab (as before)", async ({ page, loginAs }) => {
    await loginAs("finance");
    await page.goto("/#/staff/ledger", { waitUntil: "networkidle" });
    const fin = page.getByTestId("finance-workspaces");
    await expect(fin.getByTestId("finance-subtabs").getByRole("link", { name: "دفتر الحركة" })).toBeVisible();
    await expect(page.getByTestId("finance-space-eod")).toBeVisible();
    await expect(fin.getByRole("link", { name: /المنصات|منصات/ })).toHaveCount(0);
    await page.goto("/#/staff/tickets", { waitUntil: "networkidle" });
    await expect(page.getByTestId("hub-tabs").locator('[aria-current="page"]')).toHaveText(/البلاغات/);   // the tickets page is the one showing
    expect(await tabNames(page)).not.toContain("الرموز");
  });
  test("RNG9 supervisor: the Finance workspaces show only what the supervisor could open before; platforms is in the guest centre", async ({ page, loginAs }) => {
    await loginAs("supervisor");
    await page.goto("/#/staff/platforms", { waitUntil: "networkidle" });
    expect(await tabNames(page)).toContain("منصات");
    await page.goto("/#/staff/day-close", { waitUntil: "networkidle" });
    const fin = page.getByTestId("finance-workspaces");
    await expect(fin.getByTestId("finance-subtabs").getByRole("link", { name: "إقفال اليوم" })).toBeVisible();
    await expect(fin.getByRole("link", { name: /الحسابات|الحركات البنكية/ })).toHaveCount(0);
    await expect(fin.getByRole("link", { name: /منصات/ })).toHaveCount(0);
  });
});

test.describe("date picker keyboard", () => {
  test("RNG10 opening puts focus inside the dialog; Escape closes without applying and returns focus to the field; Cancel too", async ({ page, loginAs }) => {
    await loginAs("owner");
    await page.goto("/#/staff/day-summary", { waitUntil: "networkidle" });
    const trigger = page.getByRole("button", { name: /اليوم أو الفترة/ }).first();
    const before = await page.getByTestId("date-range-value").first().innerText();
    await trigger.click();
    const dialog = page.getByRole("dialog").first();
    await expect(dialog).toBeVisible();
    expect(await dialog.evaluate((d) => d.contains(document.activeElement))).toBe(true);
    await page.keyboard.press("ArrowRight").catch(() => {});
    await page.keyboard.press("Tab"); await page.keyboard.press("Enter");   // a day by keyboard, not applied until OK
    await page.keyboard.press("Escape");
    await expect(dialog).toHaveCount(0);
    await expect(trigger).toBeFocused();
    expect(await page.getByTestId("date-range-value").first().innerText()).toBe(before);
    await trigger.click();
    await page.getByRole("button", { name: "إلغاء" }).click();
    await expect(trigger).toBeFocused();
  });
});

test.describe("all branches with a period", () => {
  test("RNG11 POS settlement «جميع الفروع» + a period: the card says period and lists rows for the whole period, not only the first day", async ({ page, loginAs }) => {
    await loginAs("owner");
    await page.goto("/#/staff/pos-settlement", { waitUntil: "networkidle" });
    await page.locator('select[aria-label="الفرع النشط"]').first().selectOption({ label: "جميع الفروع" });
    await pickRange(page, /اليوم أو الفترة/, 2, 5);
    const card = page.getByTestId("pos-all-branches");
    await expect(card).toBeVisible();
    await expect(card.getByRole("heading", { name: "تسويات الفترة المختارة في جميع الفروع" })).toBeVisible();
    await expect(card.getByText("المجاميع اليومية من السندات تظهر عند اختيار فرع واحد")).toBeVisible();
    await expect(page.getByTestId("pos-range")).toHaveCount(0);   // the per-day voucher overview is one branch only
  });
});
