/**
 * Season templates (قواعد للمواسم), bounded APPLY-only v1 candidate: the manager creates a named season in
 * «تقويم الأسعار / المواسم», the template alone changes nothing, a mandatory preview counts the cells that would
 * change and the conflicts, the default apply skips a manual price, an explicit overwrite replaces it, and the
 * calendar shows the season's price exactly as a manual group edit would. Runs against the demo build only.
 */
import { test, expect } from "./fixtures";
import type { Page } from "@playwright/test";

const SHOT_DIR = process.env.E2E_SHOT_DIR ?? "test-results/screens"; // CI has no /downloads folder
const riyadhToday = () => new Date().toLocaleDateString("en-CA", { timeZone: "Asia/Riyadh" });
const plus = (iso: string, n: number) => { const d = new Date(`${iso}T00:00:00Z`); d.setUTCDate(d.getUTCDate() + n); return d.toISOString().slice(0, 10); };
const TYPE = "استوديو مريح";   // branch A's first unit type

async function shot(page: Page, project: string, name: string) {
  await page.screenshot({ path: `${SHOT_DIR}/seasons-${name}-${project}.png` });
}

test.describe("season templates (bounded APPLY-only v1)", () => {
  test("create, preview, apply with skip, then overwrite: the calendar ends exactly as the equivalent manual edit", async ({ page, loginAs, go }, testInfo) => {
    const t = riyadhToday();
    // three nights that avoid the demo's dearer Thursday/Friday nights (seeded at another price, so they would add conflicts):
    // the first Saturday, Sunday or Monday at least a week out, so the counts below hold on any weekday the suite runs
    let off = 7; while (![6, 0, 1].includes(new Date(`${plus(t, off)}T00:00:00Z`).getUTCDay())) off++;
    const from = plus(t, off), to = plus(t, off + 2);
    await loginAs("manager");
    await go("/admin/rates");
    await expect(page.getByTestId("rates-grid")).toBeVisible();

    // a manual price on the middle night: the season's only conflict
    await page.getByRole("button", { name: new RegExp(`^${TYPE} سعر النظام ${plus(t, off + 1)}`) }).click();
    await page.getByTestId("rates-edit-selected").click();
    let dlg = page.getByRole("dialog");
    await dlg.getByLabel("السعر لليلة").fill("400");
    await dlg.getByRole("button", { name: "حفظ" }).click();
    await expect(dlg).toBeHidden();
    await expect(page.getByText("حُدِّثت الخانات: 1.")).toBeVisible();

    // the seasons tab, and a template over the three nights
    await page.getByTestId("rates-mode-seasons").click();
    await expect(page.getByTestId("seasons-panel")).toBeVisible();
    await page.getByTestId("seasons-new").click();
    dlg = page.getByRole("dialog");
    await dlg.getByTestId("season-name").fill("موسم الاختبار");
    await dlg.getByTestId("season-from").fill(from);
    await dlg.getByTestId("season-to").fill(to);
    await dlg.getByLabel(TYPE).check();   // this type only: the preview counts three cells, not three per type
    await dlg.getByLabel("السعر (اختياري)").fill("250");
    await dlg.getByRole("button", { name: "حفظ القالب" }).click();
    await expect(dlg).toBeHidden();
    await expect(page.getByText("أُنشئ قالب الموسم")).toBeVisible();
    await shot(page, testInfo.project.name, "01-created");

    // the template alone changed nothing: the middle night still carries the manual price
    await page.getByTestId("rates-mode-prices").click();
    await expect(page.getByRole("button", { name: new RegExp(`^${TYPE} سعر النظام ${plus(t, off + 1)}`) })).toHaveText("400");
    await page.getByTestId("rates-mode-seasons").click();

    // preview: two nights would change, the manual one is a conflict
    await page.getByTestId("season-apply").click();
    dlg = page.getByRole("dialog");
    await expect(dlg.getByTestId("season-preview")).toBeVisible();
    await expect(dlg.getByTestId("season-preview-total")).toHaveText("2");
    await expect(dlg.getByTestId("season-preview-change")).toHaveText("2");
    await expect(dlg.getByTestId("season-preview-conflicts")).toHaveText("1");
    await shot(page, testInfo.project.name, "02-preview");

    // apply with the default skip
    await dlg.getByRole("button", { name: "تأكيد التطبيق" }).click();
    await expect(dlg).toBeHidden();
    await expect(page.getByText(/طُبِّق الموسم «موسم الاختبار»: كُتبت 2 خانة/)).toBeVisible();
    await shot(page, testInfo.project.name, "03-applied-skip");

    // the two free nights carry the season price; the manual night was kept
    await page.getByTestId("rates-mode-prices").click();
    await expect(page.getByRole("button", { name: new RegExp(`^${TYPE} سعر النظام ${from}`) })).toHaveText("250");
    await expect(page.getByRole("button", { name: new RegExp(`^${TYPE} سعر النظام ${plus(t, off + 1)}`) })).toHaveText("400");
    await expect(page.getByRole("button", { name: new RegExp(`^${TYPE} سعر النظام ${to}`) })).toHaveText("250");

    // overwrite, chosen explicitly this run: the manual price is replaced
    await page.getByTestId("rates-mode-seasons").click();
    await page.getByTestId("season-apply").click();
    dlg = page.getByRole("dialog");
    await dlg.getByTestId("season-overwrite").check();
    await expect(dlg.getByTestId("season-preview-total")).toHaveText("1");
    await expect(dlg.getByTestId("season-preview-change")).toHaveText("0");
    await expect(dlg.getByTestId("season-preview-conflicts")).toHaveText("1");
    await shot(page, testInfo.project.name, "04-preview-overwrite");
    await dlg.getByRole("button", { name: "تأكيد التطبيق" }).click();
    await expect(dlg).toBeHidden();
    await expect(page.getByText(/طُبِّق الموسم «موسم الاختبار»: كُتبت 1 خانة/)).toBeVisible();
    await page.getByTestId("rates-mode-prices").click();
    await expect(page.getByRole("button", { name: new RegExp(`^${TYPE} سعر النظام ${plus(t, off + 1)}`) })).toHaveText("250");
    await shot(page, testInfo.project.name, "05-overwritten");
  });

  test("the same journey at 390 px: create, mandatory preview and apply stay readable and usable", async ({ page, loginAs, go }, testInfo) => {
    await page.setViewportSize({ width: 390, height: 844 });
    const t = riyadhToday();
    const from = plus(t, 10), to = plus(t, 11);
    await loginAs("manager");
    await go("/admin/rates");
    await expect(page.getByTestId("rates-grid")).toBeVisible();
    await page.getByTestId("rates-mode-seasons").click();
    await expect(page.getByTestId("seasons-panel")).toBeVisible();
    await page.getByTestId("seasons-new").click();
    let dlg = page.getByRole("dialog");
    await dlg.getByTestId("season-name").fill("موسم الجوال");
    await dlg.getByTestId("season-from").fill(from);
    await dlg.getByTestId("season-to").fill(to);
    await dlg.getByLabel(TYPE).check();
    await dlg.getByLabel("السعر (اختياري)").fill("333");
    await shot(page, testInfo.project.name, "m-01-create");
    await dlg.getByRole("button", { name: "حفظ القالب" }).click();
    await expect(dlg).toBeHidden();
    await expect(page.getByText("أُنشئ قالب الموسم")).toBeVisible();
    await page.getByTestId("season-apply").click();
    dlg = page.getByRole("dialog");
    await expect(dlg.getByTestId("season-preview")).toBeVisible();
    // the demo seeds explicit prices on some nights; in skip mode the written total is exactly the change count
    const change = await dlg.getByTestId("season-preview-change").innerText();
    await expect(dlg.getByTestId("season-preview-total")).toHaveText(change);
    await shot(page, testInfo.project.name, "m-02-preview");
    // choose overwrite so every planned night is written regardless of seeded values
    await dlg.getByTestId("season-overwrite").check();
    const conflicts = Number(await dlg.getByTestId("season-preview-conflicts").innerText());
    await expect(dlg.getByTestId("season-preview-total")).toHaveText(String(Number(change) + conflicts));
    await dlg.getByRole("button", { name: "تأكيد التطبيق" }).click();
    await expect(dlg).toBeHidden();
    await expect(page.getByText(new RegExp(`طُبِّق الموسم «موسم الجوال»: كُتبت ${Number(change) + conflicts} خانة`))).toBeVisible();
    await page.getByTestId("rates-mode-prices").click();
    await expect(page.getByRole("button", { name: new RegExp(`^${TYPE} سعر النظام ${from}`) })).toHaveText("333");
    await expect(page.getByRole("button", { name: new RegExp(`^${TYPE} سعر النظام ${to}`) })).toHaveText("333");
    await shot(page, testInfo.project.name, "m-03-applied");
  });
});
