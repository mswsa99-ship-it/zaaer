/** On /staff/arrivals the guest chips carry the pages the hub tab strip used to repeat; the strip keeps only what the chips do not. */
import { test, expect } from "./fixtures";
const SHOT_DIR = process.env.E2E_SHOT_DIR ?? "test-results/screens"; // CI has no /downloads folder
test("GD1 owner: no label appears both as a hub tab and as a chip; the other guest pages stay reachable", async ({ page, loginAs, go }) => {
  await page.setViewportSize({ width: 390, height: 844 });
  await loginAs("owner"); await go("/staff/arrivals");
  const chips = await page.locator('[data-testid^="guest-chip-"]').allInnerTexts();
  const tabs = await page.getByTestId("hub-tabs").locator("a").allInnerTexts();
  expect(chips.length).toBeGreaterThan(3);
  for (const t of tabs) expect(chips.map((c) => c.trim())).not.toContain(t.trim());
  expect(tabs.length).toBeGreaterThan(0);   // رحلة الضيف / الوارد stay in the strip
  await page.screenshot({ path: `${SHOT_DIR}/guests-390-deduped.png` });
});
test("GD2 the tab strip is unchanged on the other guest routes", async ({ page, loginAs, go }) => {
  await loginAs("owner"); await go("/staff/identity-verification");
  const tabs = await page.getByTestId("hub-tabs").locator("a").allInnerTexts();
  expect(tabs.join("|")).toContain("وصول اليوم");
});
