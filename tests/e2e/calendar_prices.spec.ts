/**
 * Calendar price unification (the owner's 28 Nov 19:55 «طوره لدينا», HotelSync point 1): «تقويم الحجوزات» shows the
 * night's price on a unit's empty future cells — occupancy, price and availability in one view. The read is
 * grant-based: fn_rate_calendar requires the «rates» grant (0043); the server decides — the role matrix in legacy
 * mode, the account's page grant in individual mode (0121). These e2e tests grant and revoke through «مصفوفة
 * الصلاحيات», the demo build's decider (the demo models the legacy path); the server-level individual-mode proof is
 * the SQL suite rate_calendar_individual_mode_tests (HB15's run through 0160, 10/10: grant-holding individual
 * supervisor allowed, legacy without grant denied, exact-42501 denials). Whoever the server refuses sees the
 * calendar exactly as before — no prices, no error, and no price data in the DOM. Only an actual permission refusal
 * is hidden; a fault surfaces as «prices-error» (the classifier is unit-tested in tests/unit/permission_refusal.test.ts).
 * Past nights and nights a stay covers carry no price. The base-vs-explicit cue is font weight, not colour alone.
 * Runs against the demo build.
 */
import { test, expect, ROLE_BUTTON } from "./fixtures";
import type { Page } from "@playwright/test";

const SHOT_DIR = process.env.E2E_SHOT_DIR ?? "test-results/screens"; // CI has no /downloads folder
const riyadhToday = () => new Date().toLocaleDateString("en-CA", { timeZone: "Asia/Riyadh" });
const plus = (iso: string, n: number) => { const d = new Date(`${iso}T00:00:00Z`); d.setUTCDate(d.getUTCDate() + n); return d.toISOString().slice(0, 10); };
const permCell = (page: Page, code: string, role: string) => page.locator(`[data-testid=perm-cell][data-code='${code}'][data-role='${role}']`);

async function shot(page: Page, project: string, name: string) {
  await page.screenshot({ path: `${SHOT_DIR}/calendar-prices-${name}-${project}.png` });
}

/** the demo keeps one session per browser: sign out, then in as another role (same tab) */
async function signInAs(page: Page, role: keyof typeof ROLE_BUTTON) {
  const out = page.locator('[title="تسجيل الخروج"]:visible, [aria-label="تسجيل الخروج"]:visible').first();
  if (await out.isVisible().catch(() => false)) { await out.click(); await page.waitForURL(/#\/login(?:\?|$)/, { timeout: 15_000 }); }
  await page.goto("/#/staff/login", { waitUntil: "networkidle" });
  await page.getByRole("button", { name: ROLE_BUTTON[role] }).click();
  await page.waitForURL(/#\/(staff|admin)\//, { timeout: 15_000 });
  await page.waitForTimeout(300);
}

/** the owner changes one cell of «مصفوفة الصلاحيات» and saves it with a reason */
async function setGrant(page: Page, go: (p: string) => Promise<void>, role: string, grant: boolean) {
  await go("/admin/roles");
  await expect(page.getByTestId("perm-matrix")).toBeVisible();
  const cell = permCell(page, "rates", role);
  if (grant) await cell.check(); else await cell.uncheck();
  await page.getByTestId("perm-save").click();
  await page.getByRole("dialog").getByRole("textbox").fill("اختبار منحة تقويم الأسعار");
  await page.getByRole("dialog").getByRole("button", { name: "حفظ", exact: true }).click();
  await expect(page.getByTestId("perm-notice")).toContainText("حُفظ");
}

async function openCalendar(page: Page) {
  await page.goto("/#/staff/rooms?view=calendar", { waitUntil: "networkidle" });
  await expect(page.getByTestId("reservation-calendar")).toBeVisible();
  await expect(page.getByTestId("calendar-row").first()).toBeVisible();
}

/** the next Friday/Saturday in the 14-day window: the seed's studio type carries an explicit 300.00 night then (base 250.00) */
function nextWeekend(t: string) {
  for (let i = 0; i < 14; i++) { const d = plus(t, i); const dow = new Date(`${d}T00:00:00Z`).getUTCDay(); if (dow === 4 || dow === 5) return d; }
  throw new Error("no weekend in window");
}

test.describe("reservation calendar prices (HotelSync point 1)", () => {
  test("the manager sees the seed's night prices on empty future cells: explicit bold, base regular; never on past nights", async ({ page, loginAs }, testInfo) => {
    const t = riyadhToday();
    const weekend = nextWeekend(t);
    await loginAs("manager");
    await openCalendar(page);
    // some future empty cell carries a price
    await expect(page.getByTestId("price-cell").first()).toBeVisible();
    // seed assertion: the weekend's explicit 300.00 is bold and not marked base; the 250.00 base is regular and marked base
    const explicit = page.locator(`[data-testid="price-cell"][data-night="${weekend}"]:not([data-base])`, { hasText: "300" }).first();
    await expect(explicit).toBeVisible();
    await expect(explicit).toHaveClass(/font-bold/);
    const base = page.locator('[data-testid="price-cell"][data-base="true"]', { hasText: "250" }).first();
    await expect(base).toBeVisible();
    await expect(base).not.toHaveClass(/font-bold/);
    // the two past nights of the window carry no price
    await expect(page.locator(`[data-testid="price-cell"][data-night="${plus(t, -2)}"]`)).toHaveCount(0);
    await expect(page.locator(`[data-testid="price-cell"][data-night="${plus(t, -1)}"]`)).toHaveCount(0);
    // the cell's accessible title names the price and says «(الأساسي)» for the base — a non-colour cue
    const cell = page.getByTestId("price-cell").first();
    await expect(cell.locator("..")).toHaveAttribute("title", /السعر/);
    await expect(page.locator('[data-testid="price-cell"][data-base="true"]').first().locator("..")).toHaveAttribute("title", /\(الأساسي\)/);
    // no fault: the error line is absent
    await expect(page.getByTestId("prices-error")).toHaveCount(0);
    await shot(page, testInfo.project.name, "manager");
  });

  test("a night a stay covers carries no price", async ({ page, loginAs }, testInfo) => {
    await loginAs("manager");
    await openCalendar(page);
    await expect(page.getByTestId("calendar-segment").first()).toBeVisible();
    // DOM invariant over every row: no price-cell sits in a column a stay segment spans (columns are 1-based grid lines)
    const violations = await page.evaluate(() => {
      let bad = 0;
      for (const row of Array.from(document.querySelectorAll<HTMLElement>('[data-testid="calendar-row"]'))) {
        const segs = Array.from(row.querySelectorAll<HTMLElement>('[data-testid="calendar-segment"]'))
          .map((el) => { const m = el.style.gridColumn.match(/(\d+)\s*\/\s*(\d+)/); return m ? { a: +m[1], b: +m[2] } : null; })
          .filter((x): x is { a: number; b: number } => !!x);
        const cells = Array.from(row.querySelectorAll<HTMLElement>('[data-testid="price-cell"]'))
          .map((el) => { const m = el.parentElement?.style.gridColumn.match(/(\d+)/); return m ? +m[1] : null; })
          .filter((x): x is number => !!x);
        for (const c of cells) for (const s of segs) if (c >= s.a && c < s.b) bad++;
      }
      return bad;
    });
    expect(violations).toBe(0);
    await shot(page, testInfo.project.name, "covered");
  });

  test("the supervisor (matrix denies «rates») sees the calendar without prices, without an error, and without price data in the DOM", async ({ page, loginAs }, testInfo) => {
    await loginAs("supervisor");
    await openCalendar(page);
    await expect(page.getByTestId("price-cell")).toHaveCount(0);
    await expect(page.getByTestId("prices-error")).toHaveCount(0);
    // no price leaks into the DOM for an account without the grant: no price nodes, no base marks, no price titles
    await expect(page.locator('[data-base]')).toHaveCount(0);
    await expect(page.locator('[title*="السعر "]')).toHaveCount(0);
    await shot(page, testInfo.project.name, "supervisor");
  });

  test("granting the supervisor «rates» in the matrix shows them the prices (allow)", async ({ page, loginAs, go }, testInfo) => {
    await loginAs("owner");
    await setGrant(page, go, "supervisor", true);
    await signInAs(page, "supervisor");
    await openCalendar(page);
    await expect(page.getByTestId("price-cell").first()).toBeVisible();
    await expect(page.getByTestId("prices-error")).toHaveCount(0);
    await shot(page, testInfo.project.name, "grant-allow");
  });

  test("revoking the manager's «rates» in the matrix hides the prices without an error (deny)", async ({ page, loginAs, go }, testInfo) => {
    await loginAs("owner");
    await setGrant(page, go, "manager", false);
    await signInAs(page, "manager");
    await openCalendar(page);
    await expect(page.getByTestId("calendar-segment").first()).toBeVisible(); // the stays themselves are untouched
    await expect(page.getByTestId("price-cell")).toHaveCount(0);
    await expect(page.getByTestId("prices-error")).toHaveCount(0);
    await shot(page, testInfo.project.name, "grant-deny");
  });

  test("visual proof: phone width 390 and dark scheme keep the price layer readable", async ({ page, loginAs }, testInfo) => {
    await loginAs("manager");
    await page.setViewportSize({ width: 390, height: 844 });
    await openCalendar(page);
    await expect(page.getByTestId("price-cell").first()).toBeVisible();
    await page.getByTestId("price-cell").first().scrollIntoViewIfNeeded(); // the calendar scrolls sideways on a phone: bring the prices into the frame
    await shot(page, testInfo.project.name, "mobile390");
    await page.emulateMedia({ colorScheme: "dark" });
    await page.setViewportSize({ width: 1280, height: 800 });
    await openCalendar(page);
    await expect(page.getByTestId("price-cell").first()).toBeVisible();
    await shot(page, testInfo.project.name, "dark");
  });
});
