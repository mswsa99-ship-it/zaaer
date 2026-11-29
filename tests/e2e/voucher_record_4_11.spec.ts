/** Plan 4.11 (M11) — the reservation record lists every voucher as its own item with its number, amount and creator,
 *  arrival vouchers included; the printed voucher carries the same identity (demo data only, in-browser backend). */
import { test, expect, openAllReservations } from "./fixtures";
import type { Page } from "@playwright/test";

const SHOT_DIR = process.env.E2E_SHOT_DIR ?? "test-results/screens";

async function openByRoom(page: Page, go: (p: string) => Promise<void>, room: string, status: string) {
  await go("/staff/reservations"); await openAllReservations(page);
  await page.locator("select").filter({ has: page.locator(`option[value="${status}"]`) }).selectOption(status);
  const row = page.locator("table tbody tr").filter({ has: page.locator("td:nth-child(3)", { hasText: room }) }).first();
  await expect(row).toBeVisible();
  await row.getByRole("link", { name: "فتح" }).click();
  await page.waitForURL(/#\/staff\/reservations\/[0-9a-f-]+/);
  await expect(page.getByTestId("stay-cycle")).toBeVisible();
}

test("4.11 each voucher is its own item with number, amount and creator, arrival vouchers included", async ({ page, loginAs, go }) => {
  await loginAs("supervisor");
  await openByRoom(page, go, "203", "confirmed");
  // an arrival-flow voucher: the deposit taken inside the arrival itself
  await page.getByRole("button", { name: "قبض تأمين" }).click();
  const dlg = page.getByRole("dialog");
  await dlg.locator("input[data-money]").first().fill("50");
  const sure = dlg.getByLabel(/استلمت/);
  if (await sure.count()) await sure.first().check();
  await dlg.getByRole("button", { name: "حفظ السند" }).click();
  await expect(dlg).toBeHidden();
  await page.getByTestId("arrive-and-deliver").click();
  await expect(page.getByTestId("stay-notice")).toContainText("سُجِّل الوصول وسُلِّم رمز الصندوق");

  const card = page.locator(".card").filter({ has: page.getByRole("heading", { name: "السندات" }) });
  await expect(card).toBeVisible();
  // one independent row per voucher: a unique number and its own print action per row
  const numbers = card.locator("span.font-mono");
  const dep = numbers.filter({ hasText: /^DEP-\d{4}-\d+$/ }).first();
  const rcp = numbers.filter({ hasText: /^RCP-\d{4}-\d+$/ }).first();
  const depNumber = (await dep.innerText()).trim();
  const rcpNumber = (await rcp.innerText()).trim();
  expect(depNumber).not.toBe(rcpNumber);
  await expect(card.getByTestId(`print-voucher-${depNumber}`)).toBeVisible();
  await expect(card.getByTestId(`print-voucher-${rcpNumber}`)).toBeVisible();

  // the arrival deposit row carries its amount, kind, method and creator
  const depRow = card.getByTestId("voucher-list").locator("li", { hasText: depNumber }).first();
  await expect(depRow).toContainText("50.00");
  await expect(depRow).toContainText("قبض تأمين");
  await expect(depRow).toContainText("نقد");
  await expect(depRow).toContainText("فهد الاستقبال");
  // the stay receipt row likewise
  const rcpRow = card.getByTestId("voucher-list").locator("li", { hasText: rcpNumber }).first();
  await expect(rcpRow).toContainText("2,000.00");
  await expect(rcpRow).toContainText("سند قبض");
  await expect(rcpRow).toContainText("فهد الاستقبال");
  await card.screenshot({ path: `${SHOT_DIR}/v411-voucher-record.png` });

  // the printed voucher keeps the same identity: number, kind, amount in figures and words, creator, hotel identity
  await card.getByTestId(`print-voucher-${depNumber}`).click();
  await expect(page.getByRole("button", { name: "صفحة A4" })).toBeVisible();
  await expect(page.getByRole("button", { name: "إيصال 80 مم" })).toBeVisible();
  await page.getByRole("button", { name: "صفحة A4" }).click();
  await expect(page.getByTestId("print-identity-error")).toHaveCount(0);
  const printed = () => page.evaluate(() => [...document.querySelectorAll("iframe")].map((f) => f.contentDocument?.body?.innerText ?? "").join("\n|\n"));
  await expect.poll(printed).toContain(depNumber);
  const doc = await printed();
  for (const s of ["قبض تأمين", "50.00", "خمسون", "لا غير", "فهد الاستقبال"]) expect(doc, `printed voucher carries: ${s}`).toContain(s);
  // pixel proof of the rendered document (the print frame is 0-size by design; shown here only for the capture)
  const frame = page.locator("iframe").last();
  await frame.evaluate((f) => { (f as HTMLIFrameElement).style.cssText = "position:fixed;left:0;top:0;width:520px;height:740px;border:0;background:#fff;z-index:9999"; });
  await page.waitForTimeout(150);
  await frame.screenshot({ path: `${SHOT_DIR}/v411-voucher-print-a4.png` });
});
