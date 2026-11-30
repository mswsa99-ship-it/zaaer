/**
 * A signal from another session (a colleague's change, the person's own save elsewhere) reloads the page's data.
 * It must not close or reset a form the person is typing in. The demo test hook window.__demoSignal(table) publishes
 * the signal of one source, as the server does. History: a signal on «branches» made the branch provider show its
 * loading state again, which unmounted every open dialog; a refresh of a scope already on screen now keeps the page.
 */
import { test, expect, openAllReservations } from "./fixtures";
import type { Page } from "@playwright/test";
import { readdirSync, readFileSync, statSync } from "node:fs";
import { join } from "node:path";

/** The sources the pages really listen to: read from the deleteSignalScope("<source>") calls in src, so this list cannot drift from the code. */
function listenedSources(dir = "src"): string[] {
  const found = new Set<string>();
  for (const name of readdirSync(dir)) {
    const p = join(dir, name);
    if (statSync(p).isDirectory()) { for (const x of listenedSources(p)) found.add(x); continue; }
    if (!/\.(ts|tsx)$/.test(name)) continue;
    for (const m of readFileSync(p, "utf8").matchAll(/deleteSignalScope\("([a-z_]+)"\)/g)) found.add(m[1]);
  }
  return [...found].sort();
}

/** A colleague changes the hotel: the signal of every source arrives while the form is open. */
async function colleagueChangesTheHotel(page: Page) {
  const sources = listenedSources();
  expect(sources.length).toBeGreaterThanOrEqual(9);   // a source dropped from the pages must not shrink this probe silently
  await page.evaluate((list) => {
    const sig = (window as unknown as { __demoSignal: (t: string) => void }).__demoSignal;
    for (const t of list) sig(t);
  }, sources);
}

test("RT-FORM1 guest entry: what was typed survives a signal from another session", async ({ page, loginAs, go }) => {
  await loginAs("supervisor");
  await go("/staff/reservations"); await openAllReservations(page);
  await page.getByPlaceholder("مرجع / نزيل / جوال").fill("HMABC123");
  await page.locator("table tbody tr").filter({ hasText: "HMABC123" }).first().getByRole("link", { name: "فتح" }).click();
  await page.waitForURL(/#\/staff\/reservations\/[0-9a-f-]+/);
  await page.getByTestId(/^office-enter-/).first().click();
  const dlg = page.getByRole("dialog");
  await dlg.getByLabel("الاسم الثلاثي").fill("أحمد علي المنصوري");
  await dlg.getByLabel("رقم الوثيقة").fill("1345678901");
  await page.evaluate(() => { (window as unknown as { __marker: number }).__marker = 1; });
  await colleagueChangesTheHotel(page);
  await page.waitForTimeout(1500);   // the reload runs (60 ms signal delay plus the reads)
  await expect(dlg).toBeVisible();
  await expect(dlg.getByLabel("الاسم الثلاثي")).toHaveValue("أحمد علي المنصوري");
  await expect(dlg.getByLabel("رقم الوثيقة")).toHaveValue("1345678901");
});

test("RT-FORM2 unit switch (stay restrictions form): the reason typed survives a signal from another session", async ({ page, loginAs, go }) => {
  await loginAs("owner");
  await go("/staff/reservations");
  await openAllReservations(page);
  await page.locator("select").filter({ has: page.locator('option[value="checked_in"]') }).selectOption("checked_in");
  const row = page.locator("table tbody tr").filter({ has: page.locator("td:nth-child(3)", { hasText: "104" }) }).first();
  await row.getByRole("link", { name: "فتح" }).click();
  await page.getByRole("button", { name: "الإقامة", exact: true }).click();
  await page.getByRole("button", { name: "تبديل الوحدة" }).click();
  const dlg = page.getByRole("dialog");
  await dlg.locator("textarea").fill("طلب الضيف وحدة أكبر");
  await expect(dlg).toBeVisible();   // open before the signal
  await colleagueChangesTheHotel(page);
  await page.waitForTimeout(1500);
  await expect(dlg).toBeVisible();
  await expect(dlg.locator("textarea")).toHaveValue("طلب الضيف وحدة أكبر");
});
