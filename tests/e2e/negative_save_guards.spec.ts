/**
 * Plan 4.10, the formless save paths: each path that has no ActionForm refuses to call its write while a refused (negative)
 * number is on screen. DEMO boundary spies, not live: the demo backend reports every RPC and table read to the test hook
 * `window.__demoLatency` (target "rpc:<name>" / table name), and the demo store is persisted in localStorage.
 * Each test has a negative baseline (nothing called or changed) and a positive control (the same control writes after the correction).
 */
import { test, expect } from "./fixtures";
type Page = import("@playwright/test").Page;

const spyOn = async (page: Page) => {
  await page.addInitScript(() => { const w = window as unknown as { __spy: string[]; __demoLatency: (t: string) => number }; w.__spy = []; w.__demoLatency = (t: string) => { w.__spy.push(t); return 0; }; });
};
const calls = (page: Page, name: string) => page.evaluate((n) => (window as unknown as { __spy: string[] }).__spy.filter((t) => t === n).length, name);
const mark = (page: Page) => page.evaluate(() => { (window as unknown as { __spy: string[] }).__spy.length = 0; });
const store = async (page: Page, table: string) => { await page.waitForTimeout(500); return page.evaluate((t) => { const raw = localStorage.getItem("zaaer_demo_store_v9"); return raw ? (JSON.parse(raw)[t] ?? []).length : -1; }, table); };

test.describe("negative save guards on formless paths (demo spies, not live)", () => {
  test("NG1 journey alert-rule save: no fn_admin_alert_rule_save while -3 is on screen; one call after the correction", async ({ page, loginAs }) => {
    await spyOn(page);
    await loginAs("owner");
    await page.goto("/#/admin/journey", { waitUntil: "networkidle" });
    const rule = page.getByTestId("alert-rule").first();
    await rule.locator("label:has(input[type=checkbox])").first().click();   // a real change, so the save button shows
    const delay = rule.locator("input[type=number]").first();
    await delay.fill("-3");
    await expect(rule.getByTestId("number-negative")).toBeVisible();
    await mark(page);
    await rule.locator("button.btn-primary").click();
    await expect(page.getByText("أحد المبالغ المكتوبة غير صالح")).toBeVisible();
    expect(await calls(page, "rpc:fn_admin_alert_rule_save")).toBe(0);         // negative baseline: no write call
    await delay.fill("10");
    await expect(rule.getByTestId("number-negative")).toHaveCount(0);
    await rule.locator("button.btn-primary").click();
    await expect.poll(() => calls(page, "rpc:fn_admin_alert_rule_save")).toBe(1);   // positive control: the same button writes
  });

  test("NG2 rates clear-restrictions: no fn_rate_restrictions_set while -3 is on screen; one call after the correction", async ({ page, loginAs, go }) => {
    await spyOn(page);
    await loginAs("owner");
    await go("/admin/rates");
    await expect(page.getByTestId("rates-grid")).toBeVisible();
    await page.getByTestId("rates-mode-restrictions").click();
    const today = new Date().toLocaleDateString("en-CA", { timeZone: "Asia/Riyadh" });
    const d = new Date(`${today}T00:00:00Z`); d.setUTCDate(d.getUTCDate() + 3); const night = d.toISOString().slice(0, 10);
    await page.getByRole("button", { name: new RegExp(`^استوديو مريح القيود ${night}`) }).click();
    await page.getByTestId("rates-edit-selected").click();
    const dlg = page.getByRole("dialog");
    await dlg.getByTestId("restr-min-stay").fill("-3");
    await expect(dlg.getByTestId("number-negative")).toBeVisible();
    await mark(page);
    await dlg.getByTestId("restr-clear").click();
    await expect(dlg.getByText("أحد المبالغ المكتوبة غير صالح")).toBeVisible();
    expect(await calls(page, "rpc:fn_rate_restrictions_set")).toBe(0);
    await dlg.getByTestId("restr-min-stay").fill("3");
    await expect(dlg.getByTestId("number-negative")).toHaveCount(0);
    await dlg.getByTestId("restr-clear").click();
    await expect.poll(() => calls(page, "rpc:fn_rate_restrictions_set")).toBe(1);
  });

  test("NG3 founding propose: no snapshot read while -2 is on screen; reads happen after the correction", async ({ page, loginAs, go }) => {
    await spyOn(page);
    await loginAs("owner");
    await go("/admin/structure");
    await page.getByRole("button", { name: "مساعد العمليات" }).click();
    await page.getByTestId("ops-tab-founding").click();
    const panel = page.getByTestId("roomai-founding");
    await expect(panel).toBeVisible();
    await panel.getByTestId("rfo-step-structure").click();
    const floors = panel.locator("input[type=number]").first();
    await floors.fill("-2");
    await expect(panel.getByTestId("number-negative")).toBeVisible();
    await mark(page);
    await panel.getByTestId("rfo-propose").click();
    await expect(panel.getByTestId("rfo-batch-note")).toContainText("غير صالح");
    expect(await calls(page, "blocks")).toBe(0);                                 // no read, so no proposal either
    await expect(panel.getByTestId("rfo-draft")).toHaveCount(0);
    await floors.fill("3");
    await panel.getByTestId("rfo-propose").click();
    await expect.poll(() => calls(page, "blocks")).toBeGreaterThan(0);          // positive control
    await expect(panel.getByTestId("rfo-draft").first()).toBeVisible();
  });

  test("NG4 founding apply: no room_categories row while -5 is on screen; one row after the correction", async ({ page, loginAs, go }) => {
    await loginAs("owner");
    await go("/admin/room-categories");
    await page.getByRole("button", { name: "مساعد العمليات" }).click();
    await page.getByTestId("ops-tab-founding").click();
    const panel = page.getByTestId("roomai-founding");
    await panel.getByTestId("rfo-propose").click();
    const card = panel.getByTestId("rfo-draft").first();
    await card.getByRole("button", { name: "تعديل" }).click();
    const price = card.getByPlaceholder("اكتب المبلغ");
    await price.fill("250");
    await price.fill("-5");                                                      // the parent keeps 250, the refused text stays visible
    await expect(card.getByTestId("number-negative")).toBeVisible();
    await panel.getByTestId("rfo-draft").getByRole("checkbox").first().check();
    const before = await store(page, "room_categories");
    await panel.getByTestId("rfo-confirm").click();
    await expect(panel.getByTestId("rfo-batch-note")).toContainText("غير صالح");
    expect(await store(page, "room_categories")).toBe(before);                   // negative baseline: the stored state is unchanged
    await price.fill("250");
    await expect(card.getByTestId("number-negative")).toHaveCount(0);
    await panel.getByTestId("rfo-confirm").click();
    await expect(card.getByText("تمت الإضافة")).toBeVisible();
    expect(await store(page, "room_categories")).toBe(before + 1);               // positive control: the same button writes
  });
});
