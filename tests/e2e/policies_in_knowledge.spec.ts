/**
 * «السياسات» is a section of «قاعدة المعرفة» (merge of two tabs). Touched surface only: the old route leads to the
 * section, the section shows the policies with their own actions, the hub no longer lists a separate tab, and the
 * Q&A tabs still work. No data model, RPC or permission change is under test.
 */
import { test, expect } from "./fixtures";

test.describe("policies inside the knowledge base", () => {
  test("PK1 /admin/policies leads to the policies section of the knowledge page", async ({ page, loginAs, go }) => {
    await loginAs("owner"); await go("/admin/policies");
    await expect(page).toHaveURL(/#\/admin\/knowledge\?section=policies/);
    await expect(page.getByTestId("kb-tab-policies")).toBeVisible();
    await expect(page.getByRole("button", { name: "سياسة جديدة", exact: true })).toBeVisible();
    await expect(page.getByRole("heading", { name: "قاعدة المعرفة" })).toBeVisible();
  });
  test("PK2 the Q&A tabs and the policies section switch without losing the page", async ({ page, loginAs, go }) => {
    await loginAs("owner"); await go("/admin/knowledge");
    await expect(page.getByRole("button", { name: "سؤال وجواب", exact: true })).toBeVisible();
    await page.getByTestId("kb-tab-policies").click();
    await expect(page.getByRole("button", { name: "سؤال وجواب", exact: true })).toHaveCount(0);   // Q&A add belongs to the Q&A tab
    await expect(page.getByRole("button", { name: "سياسة جديدة", exact: true })).toBeVisible();
    await page.getByRole("button", { name: /^بلا إجابة/ }).click();
    await expect(page.getByRole("button", { name: "سياسة جديدة", exact: true })).toHaveCount(0);
    await page.getByRole("button", { name: "الأسئلة والأجوبة", exact: true }).first().click();
    await expect(page.getByRole("button", { name: "سؤال وجواب", exact: true })).toBeVisible();
  });
  test("PK3 one branch picker; the property hub has no separate policies tab", async ({ page, loginAs, go }) => {
    await loginAs("owner"); await go("/admin/knowledge?section=policies");
    await expect(page.getByTestId("kb-tab-policies")).toBeVisible();
    await expect(page.getByRole("tab", { name: "السياسات" })).toHaveCount(0);
    await expect(page.getByRole("link", { name: "السياسات", exact: true })).toHaveCount(0);
  });
  test("PK4 a policy is added from the section", async ({ page, loginAs, go }) => {
    await loginAs("owner"); await go("/admin/knowledge?section=policies");
    await page.getByRole("button", { name: "سياسة جديدة", exact: true }).click();
    await expect(page.getByRole("dialog")).toBeVisible();
    await page.keyboard.press("Escape");
    await expect(page.getByRole("dialog")).toBeHidden();
  });
});

/** Individual-mode page matrix, through the demo backend's test-support override (sessionStorage key, demo only; no account or row is changed). */
const asIndividual = (pages: Record<string, { view: boolean }>) => (page: import("@playwright/test").Page) =>
  page.addInitScript((p) => sessionStorage.setItem("zaaer_demo_page_access", JSON.stringify({ pages: p })), pages);
const POL = "/admin/policies", KB = "/admin/knowledge";
test.describe("policies inside the knowledge base, individual page access", () => {
  test("PK5 knowledge only: the section is not offered and the old route does not open policies", async ({ page, loginAs, go }) => {
    await asIndividual({ [KB]: { view: true } })(page); await loginAs("manager"); await go(KB);
    await expect(page.getByRole("heading", { name: "قاعدة المعرفة" })).toBeVisible();
    await expect(page.getByTestId("kb-tab-policies")).toHaveCount(0);
    await go(POL); await expect(page.getByRole("button", { name: "سياسة جديدة", exact: true })).toHaveCount(0);
  });
  test("PK6 policies only: the policies page opens by itself, not through the knowledge page", async ({ page, loginAs, go }) => {
    await asIndividual({ [POL]: { view: true } })(page); await loginAs("manager"); await go(POL);
    await expect(page.getByRole("button", { name: "سياسة جديدة", exact: true })).toBeVisible();
    await expect(page.getByTestId("kb-tab-policies")).toHaveCount(0);
    await go(KB); await expect(page.getByRole("heading", { name: "قاعدة المعرفة" })).toHaveCount(0);
  });
  test("PK7 both: the section shows inside knowledge and the old route leads to it", async ({ page, loginAs, go }) => {
    await asIndividual({ [POL]: { view: true }, [KB]: { view: true } })(page); await loginAs("manager"); await go(POL);
    await expect(page).toHaveURL(/#\/admin\/knowledge\?section=policies/);
    await expect(page.getByTestId("kb-tab-policies")).toBeVisible();
    await expect(page.getByRole("button", { name: "سياسة جديدة", exact: true })).toBeVisible();
  });
  test("PK8 neither: both routes are closed", async ({ page, loginAs, go }) => {
    await asIndividual({ "/staff/inbox": { view: true } })(page); await loginAs("manager");
    for (const r of [KB, POL]) { await go(r); await expect(page.getByRole("button", { name: "سياسة جديدة", exact: true })).toHaveCount(0); await expect(page.getByTestId("kb-tab-policies")).toHaveCount(0); }
  });
});
