/** 0165 operator-dashboard 48h alert: read-only view, three states (demo build, not live). */
import { test, expect } from "./fixtures";
const KEY = "zaaer_demo_store_v9";
async function seedStates(page: import("@playwright/test").Page) {
  await page.evaluate((key) => {
    const raw = JSON.parse(localStorage.getItem(key) ?? "{}");
    const base = raw.organizations[0];
    const now = Date.now();
    const mk = (id: string, name: string, extra: Record<string, unknown>) => ({ ...base, id, name_ar: name, slug: id, ...extra });
    raw.organizations = [
      { ...base, name_ar: "فندق نشط (بلا تنبيه)" },
      mk("d0000000-0000-0000-0000-0000000000a1", "فندق بلا تفاعل", {}),
      mk("d0000000-0000-0000-0000-0000000000a2", "فندق حالته غير معروفة", {}),
      mk("d0000000-0000-0000-0000-0000000000a3", "فندق منسحب", { exited_at: new Date(now - 864e5).toISOString() }),
    ];
    const ev = (org: string, hoursAgo: number) => ({ id: crypto.randomUUID(), organization_id: org, actor_id: "a0000000-0000-0000-0000-000000000001", created_at: new Date(now - hoursAgo * 36e5).toISOString() });
    raw.audit_events = [...(raw.audit_events ?? []).filter((e: { organization_id: string }) => e.organization_id !== "x"), ev(base.id, 1), ev("d0000000-0000-0000-0000-0000000000a1", 100)];
    localStorage.setItem(key, JSON.stringify(raw));
  }, KEY);
}
for (const [w, h, tag] of [[1366, 900, "desktop"], [390, 844, "mobile"]] as const) {
  test(`PA1 operator sees the three alert states read-only at ${tag}`, async ({ page, go, loginAs }) => {
    await page.setViewportSize({ width: w, height: h });
    await loginAs("owner"); // first write makes the demo store persist, so the extra hotels can be seeded
    await page.waitForTimeout(600);
    await seedStates(page);
    await page.evaluate(() => sessionStorage.clear());
    await page.reload({ waitUntil: "networkidle" });
    await go("/platform/login");
    await page.getByRole("button", { name: "مشغّل المنصة (عرض تجريبي)" }).click();
    await expect(page).toHaveURL(/#\/platform$/);
    const tones = await page.locator("[data-testid=activity]:visible").evaluateAll((els) => els.map((e) => e.getAttribute("data-tone")));
    expect(tones.sort()).toEqual(["alert", "ok", "ok", "unknown"]);
    await expect(page.getByTestId("activity-summary")).toContainText("1 بدون تفاعل");
    await expect(page.getByTestId("activity-summary")).toContainText("1 حالة غير معروفة");
    expect(await page.evaluate(() => document.documentElement.scrollWidth - innerWidth)).toBeLessThanOrEqual(0);
    await page.screenshot({ path: `/tmp/proof/alert-${tag}.png`, fullPage: true });
  });
}
