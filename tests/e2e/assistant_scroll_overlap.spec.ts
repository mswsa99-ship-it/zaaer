/**
 * Plan 6.11 mid-scroll subcase: the existing sweep proves the RESTING state covers no control; this spec
 * captures the WHILE-SCROLLING state with real pixels — the button must be shrunk (data-collapsed, scale 0.6)
 * while the page is moving, and it records exactly which element sits under the shrunk button at the page
 * bottom, so the admitted residual overlap is measured and visible, not assumed.
 */
import { test, expect } from "./fixtures";

test("assistant button shrinks while scrolling and its residual cover at the bottom is measured", async ({ page, loginAs, go }, testInfo) => {
  await page.setViewportSize({ width: 390, height: 844 });
  await loginAs("owner");
  await go("/staff/ledger");
  const fab = page.getByTestId("ops-copilot-fab");
  await expect(fab).toBeVisible();
  const fullBox = (await fab.boundingBox())!;

  // Scroll down continuously; sample mid-motion before the settle timer restores the button.
  await page.evaluate(() => {
    let y = 0;
    const step = () => { y += 300; window.scrollTo(0, y); if (y < document.documentElement.scrollHeight) requestAnimationFrame(step); };
    requestAnimationFrame(step);
  });
  await expect(fab).toHaveAttribute("data-collapsed", "true", { timeout: 5_000 });
  // the shrink is a 200ms CSS transition that starts when data-collapsed appears: sample the box until it has finished shrinking
  // (the settle timer restores the button after 700ms without scroll), instead of reading it on the very first frame.
  let midBox = (await fab.boundingBox())!;
  await expect.poll(async () => { midBox = (await fab.boundingBox()) ?? midBox; return midBox.width * midBox.height; }, { timeout: 1_500, intervals: [25] }).toBeLessThan(fullBox.width * fullBox.height * 0.6);
  await page.screenshot({ path: testInfo.outputPath("fab-mid-scroll-collapsed.png") });

  // Let the scroll settle at the very bottom, then measure what the shrunk button still covers.
  await page.evaluate(() => window.scrollTo(0, document.documentElement.scrollHeight));
  await page.waitForTimeout(300);
  const _bottomBox = (await fab.boundingBox())!;
  const covered = await page.evaluate(() => {
    const fab = document.querySelector('[data-testid="ops-copilot-fab"]')!;
    const r = fab.getBoundingClientRect();
    const el = document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2);
    if (!el || el === fab || fab.contains(el)) return null;
    return `${el.tagName.toLowerCase()}:${(el.textContent ?? "").trim().slice(0, 60)}`;
  });
  await page.screenshot({ path: testInfo.outputPath("fab-bottom-collapsed.png") });

  const areaFull = fullBox.width * fullBox.height;
  const areaMid = midBox.width * midBox.height;
  console.info(`FAB full ${fullBox.width}x${fullBox.height}=${areaFull}px², mid-scroll ${midBox.width.toFixed(0)}x${midBox.height.toFixed(0)}=${areaMid.toFixed(0)}px² (${(100 * areaMid / areaFull).toFixed(0)}%), bottom cover: ${covered ?? "nothing (clear)"}`);
  // The shrink is the mitigation: mid-scroll the button must be materially smaller.
  expect(areaMid).toBeLessThan(areaFull * 0.6);
});
