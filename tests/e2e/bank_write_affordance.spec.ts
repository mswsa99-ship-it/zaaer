// Individual-mode bank write affordances in the DEMO browser build only (synthetic page-access override, src/demo/permissions.ts).
// Server enforcement is proven in SQL (0124/0160); these checks only show the buttons follow the approved edit contract.
import { test, expect } from "./fixtures";
import type { Page } from "@playwright/test";

const P = "/admin/bank-mail";
async function setAccess(page: Page, v: { pages: Record<string, Record<string, boolean>>; sensitive: string[] }) {
  await page.evaluate((x) => sessionStorage.setItem("zaaer_demo_page_access", JSON.stringify(x)), v);
}
async function prepare(page: Page, loginAs: (r: "owner" | "manager") => Promise<void>, go: (p: string) => Promise<void>) {
  await loginAs("owner");
  await go("/staff/bank");
  await page.getByRole("tab", { name: "غير المنسوبة" }).click();
  await page.getByTestId("bank-movement").filter({ hasText: "777****555" }).getByRole("button", { name: "نسبتها لحساب فرع" }).click();
  const d1 = page.getByRole("dialog");
  const select = d1.getByLabel("حساب الفرع");
  const value = await select.locator("option", { hasText: "الرياض" }).first().getAttribute("value");
  await select.selectOption(value!);
  await d1.locator("textarea").fill("حساب فرع الرياض");
  await d1.getByRole("button", { name: "نسبتها", exact: true }).click();
  await expect(d1).toBeHidden();
}
async function asManager(page: Page, loginAs: (r: "owner" | "manager") => Promise<void>, go: (p: string) => Promise<void>, v: Parameters<typeof setAccess>[1] | null) {
  // keep the demo store (localStorage); drop only the signed-in session, then reload so the in-memory session resets
  await page.waitForTimeout(600); // the demo store persists on a 150ms debounce
  await page.evaluate(() => { sessionStorage.clear(); });
  await page.reload({ waitUntil: "networkidle" });
  await loginAs("manager");
  if (v) { await setAccess(page, v); await page.reload({ waitUntil: "networkidle" }); }
  await go("/staff/bank");
  await page.getByRole("tab", { name: "حركات الفرع" }).click();
  return page.getByTestId("bank-movement").filter({ hasText: "+2.00" });
}
const BTN = { match: "مطابقة", convert: /تسجيلها إيراد|تحويلها لسند/ };

test.describe("bank write affordances, individual mode (demo override)", () => {
  test("BW1 add-only with the sensitive grant: movement visible, no match/convert", async ({ page, loginAs, go }) => {
    await prepare(page, loginAs, go);
    const mv = await asManager(page, loginAs, go, { pages: { "/staff/bank": { view: true }, [P]: { view: true, add: true } }, sensitive: ["bank.manage"] });
    await expect(mv).toContainText("بانتظار المطابقة");
    await expect(mv.getByRole("button", { name: BTN.match, exact: true })).toHaveCount(0);
    await expect(mv.getByRole("button", { name: BTN.convert })).toHaveCount(0);
  });
  test("BW2 edit with the sensitive grant: match and convert offered", async ({ page, loginAs, go }) => {
    await prepare(page, loginAs, go);
    const mv = await asManager(page, loginAs, go, { pages: { "/staff/bank": { view: true }, [P]: { view: true, edit: true } }, sensitive: ["bank.manage"] });
    await expect(mv.getByRole("button", { name: BTN.match, exact: true })).toBeVisible();
    await expect(mv.getByRole("button", { name: BTN.convert })).toBeVisible();
  });
  test("BW3 edit without the sensitive grant: not offered", async ({ page, loginAs, go }) => {
    await prepare(page, loginAs, go);
    const mv = await asManager(page, loginAs, go, { pages: { "/staff/bank": { view: true }, [P]: { view: true, edit: true } }, sensitive: [] });
    await expect(mv.getByRole("button", { name: BTN.match, exact: true })).toHaveCount(0);
    await expect(mv.getByRole("button", { name: BTN.convert })).toHaveCount(0);
  });
  test("BW4 control: legacy manager without the override keeps what the screen showed", async ({ page, loginAs, go }) => {
    await prepare(page, loginAs, go);
    const mv = await asManager(page, loginAs, go, null);
    await expect(mv).toContainText("بانتظار المطابقة");
  });
});
