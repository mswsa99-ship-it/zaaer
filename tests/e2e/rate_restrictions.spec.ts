/**
 * 0158 (tranche 1) — stay restrictions per unit type and night (min stay, closed to arrival, stop sell):
 * the manager sets them in «الأسعار / القيود», the booking wizard blocks a violating stay on a direct source,
 * the owner or a manager overrides with a recorded reason, a platform booking is recorded with an amber review
 * note (amendment 2), an extension into a stop-sell night is refused with the same override path (amendment 1),
 * and «تقويم الحجوزات» marks the restricted nights read-only. Runs against the demo build only.
 */
import { test, expect, bookingNext, fillGuest, pickRange, createReservation } from "./fixtures";
import type { Page } from "@playwright/test";

const SHOT_DIR = process.env.E2E_SHOT_DIR ?? "test-results/screens"; // CI has no /downloads folder
const riyadhToday = () => new Date().toLocaleDateString("en-CA", { timeZone: "Asia/Riyadh" });
const plus = (iso: string, n: number) => { const d = new Date(`${iso}T00:00:00Z`); d.setUTCDate(d.getUTCDate() + n); return d.toISOString().slice(0, 10); };
const TYPE = "استوديو مريح";   // branch A's first unit type, the wizard's default
const dmY = (iso: string) => `${iso.slice(8, 10)}/${iso.slice(5, 7)}/${iso.slice(0, 4)}`;   // as the violation lines render the night

async function shot(page: Page, project: string, name: string) {
  await page.screenshot({ path: `${SHOT_DIR}/0158-${name}-${project}.png` });
}

/** Sets the restrictions of one night of a unit type through «الأسعار / القيود» (the caller is the owner or a manager). */
async function setRestriction(page: Page, go: (p: string) => Promise<void>, night: string, set: { minStay?: string; cta?: boolean; ss?: boolean }, type: string = TYPE) {
  await go("/admin/rates");
  await expect(page.getByTestId("rates-grid")).toBeVisible();
  await page.getByTestId("rates-mode-restrictions").click();
  await page.getByRole("button", { name: new RegExp(`^${type} القيود ${night}`) }).click();
  await page.getByTestId("rates-edit-selected").click();
  const dlg = page.getByRole("dialog");
  if (set.minStay != null) await dlg.getByTestId("restr-min-stay").fill(set.minStay);
  if (set.cta) await dlg.getByTestId("restr-cta").check();
  if (set.ss) await dlg.getByTestId("restr-stop-sell").check();
  await dlg.getByRole("button", { name: "حفظ القيود" }).click();
  await expect(dlg).toBeHidden();
  await expect(page.getByText("حُدِّثت الخانات: 1.")).toBeVisible();
}

/** Opens the new-booking wizard on «استوديو مريح» with the given dates. */
async function openWizard(page: Page, from: string, to: string) {
  await page.goto("/#/staff/reservations/new", { waitUntil: "networkidle" });
  await expect(page.getByRole("heading", { name: "حجز جديد", exact: true })).toBeVisible();
  const typeSelect = page.getByRole("combobox", { name: "نوع الوحدة", exact: true });
  await expect(typeSelect.locator("option", { hasText: TYPE }).first()).toBeAttached();
  const value = await typeSelect.locator("option", { hasText: TYPE }).first().getAttribute("value");
  await typeSelect.selectOption(value!);
  await pickRange(page, "الوصول", from);
  await pickRange(page, "المغادرة", to);
}

async function signOut(page: Page) {
  await page.locator('[title="تسجيل الخروج"]:visible, [aria-label="تسجيل الخروج"]:visible').first().click();
  await expect(page).toHaveURL(/#\/login(?:\?|$)/);
}

test.describe("stay restrictions (0158 tranche 1)", () => {
  test("the manager sets a restriction in the calendar and the cells carry its marks; «تقويم الحجوزات» marks the night read-only", async ({ page, loginAs, go }, testInfo) => {
    const t = riyadhToday();
    await loginAs("manager");
    await setRestriction(page, go, t, { minStay: "2", cta: true, ss: true });
    // the cell carries the three marks
    const cell = page.locator(`[data-testid="restr-cell"][data-night="${t}"][data-type="${TYPE}"]`);
    await expect(cell.getByTestId("restr-mark-minstay")).toHaveText("2+");
    await expect(cell.getByTestId("restr-mark-arrival")).toBeVisible();
    await expect(cell.getByTestId("restr-mark-stopsell")).toBeVisible();
    await shot(page, testInfo.project.name, "rates-restrictions-marks");
    // the prices mode is untouched
    await page.getByTestId("rates-mode-prices").click();
    await expect(page.getByTestId("rates-grid")).toBeVisible();
    // the reservation calendar marks the night, read-only
    await page.goto("/#/staff/rooms?view=calendar", { waitUntil: "networkidle" });
    const mark = page.locator(`[data-testid="restr-mark"][data-night="${t}"]`).first();
    await expect(mark).toBeVisible();
    await expect(mark).toHaveAttribute("title", /إيقاف بيع/);
    await shot(page, testInfo.project.name, "rooms-calendar-marks");
  });

  test("stop sell blocks the wizard's save on a direct source; the manager overrides with a recorded reason", async ({ page, loginAs, go }, testInfo) => {
    const t = riyadhToday();
    await loginAs("manager");
    await setRestriction(page, go, t, { ss: true });
    await openWizard(page, t, plus(t, 1));
    // the red block shows from step 1, with the rule and the night
    await expect(page.getByTestId("restriction-block").first()).toBeVisible();
    await expect(page.getByTestId("restriction-lines").first()).toContainText("إيقاف بيع");
    await expect(page.getByTestId("restriction-lines").first()).toContainText(dmY(t));
    await shot(page, testInfo.project.name, "wizard-step1-blocked");
    await bookingNext(page);
    await fillGuest(page, "ضيف قيد البيع", "0501234567");
    await bookingNext(page);
    await expect(page.getByTestId("step-3")).toBeVisible();
    // the normal save is disabled and says why; the manager gets the explicit override action
    await expect(page.locator('[data-testid="restriction-block"]:visible')).toBeVisible();
    await expect(page.getByTestId("create-reservation")).toBeDisabled();
    await expect(page.getByTestId("create-block-reason")).toContainText("تخالف قيد إقامة");
    const ov = page.getByTestId("restriction-override");
    await expect(ov).toBeVisible();
    await shot(page, testInfo.project.name, "wizard-blocked-override");
    // a reason under 3 letters keeps the override action off
    await expect(page.getByTestId("create-reservation-override")).toBeDisabled();
    await page.getByTestId("restriction-override-reason").fill("طلب الإدارة العليا");
    await page.getByTestId("create-reservation-override").click();
    await page.waitForURL(/#\/staff\/reservations\/[0-9a-f-]+/, { timeout: 15_000 });
  });

  test("min stay blocks a one-night stay and passes at its boundary of two nights", async ({ page, loginAs, go }) => {
    const t = riyadhToday();
    await loginAs("manager");
    await setRestriction(page, go, t, { minStay: "2" });
    await openWizard(page, t, plus(t, 1));
    await expect(page.getByTestId("restriction-block").first()).toBeVisible();
    await expect(page.getByTestId("restriction-lines").first()).toContainText("ليلتان");
    // two nights pass: the block clears as soon as the quote does
    await pickRange(page, "المغادرة", plus(t, 2));
    await expect(page.getByTestId("restriction-block")).toHaveCount(0);
    await bookingNext(page);
    await fillGuest(page, "ضيف الحد الأدنى", "0501234567");
    await bookingNext(page);
    await expect(page.getByTestId("create-reservation")).toBeEnabled();
  });

  test("closed to arrival blocks a stay arriving that night; an arrival the next night passes", async ({ page, loginAs, go }) => {
    const t = riyadhToday();
    await loginAs("manager");
    await setRestriction(page, go, t, { cta: true });
    await openWizard(page, t, plus(t, 2));
    await expect(page.getByTestId("restriction-block").first()).toBeVisible();
    await expect(page.getByTestId("restriction-lines").first()).toContainText("مغلق");
    // moving the arrival one night later leaves the rule's night
    await pickRange(page, "الوصول", plus(t, 1));
    await expect(page.getByTestId("restriction-block")).toHaveCount(0);
  });

  test("the supervisor sees no restrictions editor and no override action; the block still applies", async ({ page, loginAs, go }, testInfo) => {
    const t = riyadhToday();
    await loginAs("manager");
    await setRestriction(page, go, t, { ss: true });
    await signOut(page);
    await loginAs("supervisor");
    // the rates calendar itself is not the supervisor's page — no restrictions editor anywhere for the role
    await go("/admin/rates");
    await expect(page.getByRole("heading", { name: "هذه الصفحة غير متاحة لدورك" })).toBeVisible();
    await expect(page.getByTestId("rates-modes")).toHaveCount(0);
    // the wizard blocks the same, without the override action
    await openWizard(page, t, plus(t, 1));
    await expect(page.getByTestId("restriction-block").first()).toBeVisible();
    await bookingNext(page);
    await fillGuest(page, "ضيف المشرف", "0501234567");
    await bookingNext(page);
    await expect(page.getByTestId("create-reservation")).toBeDisabled();
    await expect(page.locator('[data-testid="restriction-override"]:visible')).toHaveCount(0);
    await shot(page, testInfo.project.name, "wizard-blocked-supervisor");
  });

  test("a platform booking that breaks a rule is recorded with an amber note and reaches the owner's review list", async ({ page, loginAs, go }, testInfo) => {
    const t = riyadhToday();
    await loginAs("owner");
    await setRestriction(page, go, t, { ss: true });
    await openWizard(page, t, plus(t, 1));
    // a direct source is still the red block
    await expect(page.getByTestId("restriction-block").first()).toBeVisible();
    await bookingNext(page);
    await fillGuest(page, "ضيف المنصة", "0501234567");
    await bookingNext(page);
    await expect(page.getByTestId("step-3")).toBeVisible();
    // pick the platform source: the notice turns amber and the save stays on
    const srcSel = page.getByRole("combobox", { name: "مصدر الحجز" });
    await expect(srcSel.locator("option", { hasText: "Booking.com" }).first()).toBeAttached();
    const srcVal = await srcSel.locator("option", { hasText: "Booking.com" }).first().getAttribute("value");
    await srcSel.selectOption(srcVal!);
    await page.getByLabel("رقم الحجز في المنصة").fill("BK-12345");
    await page.getByTestId("platform-collects").selectOption("property");
    await expect(page.locator('[data-testid="restriction-review-note"]:visible')).toBeVisible();
    await expect(page.locator('[data-testid="restriction-block"]:visible')).toHaveCount(0);
    await expect(page.locator('[data-testid="restriction-review-note"]:visible')).toContainText("سيُسجَّل الحجز مع تنبيه مراجعة");
    await expect(page.getByTestId("create-reservation")).toBeEnabled();
    await expect(page.locator('[data-testid="restriction-override"]:visible')).toHaveCount(0);
    await shot(page, testInfo.project.name, "wizard-external-amber");
    await page.getByTestId("create-reservation").click();
    await page.waitForURL(/#\/staff\/reservations\/[0-9a-f-]+/, { timeout: 15_000 });
    // the review item carries the new kind's Arabic label
    await go("/admin/review");
    await expect(page.getByText("حجز منصة يخالف قيد إقامة").first()).toBeVisible();
  });

  test("an extension into a stop-sell night is refused; the manager's override extends it with a recorded reason", async ({ page, loginAs, go }) => {
    const t = riyadhToday();
    await loginAs("manager");
    const url = await createReservation(page, "ضيف التمديد", "0507654321");
    await setRestriction(page, go, plus(t, 1), { ss: true });
    await page.goto(url, { waitUntil: "networkidle" });
    await page.getByRole("button", { name: "الإقامة", exact: true }).click();
    await page.getByRole("button", { name: "تغيير المغادرة / تمديد" }).click();
    const dlg = page.getByRole("dialog");
    await dlg.locator("input[type=date]").fill(plus(t, 2));
    await dlg.locator("textarea").fill("طلب الضيف ليلة إضافية");
    await dlg.getByRole("button", { name: "تطبيق" }).click();
    // refused, with the server's reason; the manager gets the override box in the same dialog
    await expect(dlg.getByText(/إيقاف بيع/)).toBeVisible();
    const ov = dlg.getByTestId("extend-restriction-override");
    await expect(ov).toBeVisible();
    await dlg.getByTestId("extend-override-reason").fill("موافقة الإدارة على التمديد");
    await dlg.getByTestId("extend-override-submit").click();
    await expect(dlg).toBeHidden();
    await expect(page.getByText(plus(t, 2)).first()).toBeVisible();
  });

  test("a type switch into a stop-sell night is refused; the manager's override switches it with a recorded reason", async ({ page, loginAs, go }, testInfo) => {
    const t = riyadhToday();
    const OTHER = "شقة بغرفة نوم";   // another type of branch A, so the switch re-prices and the stop-sell span binds
    await loginAs("manager");
    const url = await createReservation(page, "ضيف التبديل", "0507778899");   // tonight → tomorrow, «استوديو مريح»
    await setRestriction(page, go, t, { ss: true }, OTHER);
    await page.goto(url, { waitUntil: "networkidle" });
    await page.getByRole("button", { name: "الإقامة", exact: true }).click();
    await page.getByRole("button", { name: "تبديل الوحدة" }).click();
    const dlg = page.getByRole("dialog");
    const roomSel = dlg.getByRole("combobox");
    await expect.poll(() => roomSel.locator("option").count()).toBeGreaterThan(1);
    const opt = roomSel.locator("option", { hasText: OTHER }).first();
    await expect(opt).toBeAttached();
    const roomNumber = ((await opt.textContent()) ?? "").split("·")[0].trim();
    await roomSel.selectOption((await opt.getAttribute("value"))!);
    await dlg.locator("textarea").fill("طلب الضيف وحدة أكبر");
    await dlg.getByRole("button", { name: "تبديل", exact: true }).click();
    // refused, with the server's reason; the manager gets the override box in the same dialog
    await expect(dlg.getByText(/إيقاف بيع/)).toBeVisible();
    await expect(dlg.getByTestId("switch-restriction-override")).toBeVisible();
    await shot(page, testInfo.project.name, "switch-override");
    await dlg.getByTestId("switch-override-reason").fill("موافقة الإدارة على التبديل");
    await dlg.getByTestId("switch-override-submit").click();
    await expect(dlg).toBeHidden();
    // the room number also sits in a span hidden on small screens; assert a visible occurrence
    await expect(page.getByText(roomNumber).filter({ visible: true }).first()).toBeVisible();
  });
});

test.describe("stay restriction marks in the stacked all-branches calendar (0158 tranche 1, demo build, synthetic)", () => {
  test("RA01 two branches with the SAME unit type name: the owner's all-branches calendar marks only the branch that has the restriction; one branch alone is unchanged", async ({ page, loginAs, go }, testInfo) => {
    const t = riyadhToday();
    await loginAs("owner");
    // Jeddah's unit type takes branch A's type name, so a name can no longer tell the two branches apart
    await page.evaluate((name) => {
      const KEY = "zaaer_demo_store_v9"; const s = JSON.parse(localStorage.getItem(KEY)!);
      for (const c of s.room_categories) if (c.name_ar === "غرفة فندقية") c.name_ar = name;
      localStorage.setItem(KEY, JSON.stringify(s));
    }, TYPE);
    await page.reload({ waitUntil: "networkidle" });
    await setRestriction(page, go, t, { ss: true });          // branch A's type only (the active branch)
    // one branch alone: the mark is on branch A's rows
    await page.goto("/#/staff/rooms?view=calendar", { waitUntil: "networkidle" });
    await expect(page.locator(`[data-testid="restr-mark"][data-night="${t}"]`).first()).toBeVisible();
    // all branches: rows of both branches show the same type name; only branch A's rows carry the mark
    await page.locator('select[aria-label="الفرع النشط"]').first().selectOption({ label: "جميع الفروع" });
    await expect(page.locator('[data-testid="calendar-row"]').filter({ hasText: /جدة/ }).first()).toBeVisible();
    await expect(page.locator(`[data-testid="restr-mark"][data-night="${t}"]`).first()).toBeVisible({ timeout: 10_000 });
    const jeddahRows = page.locator('[data-testid="calendar-row"]').filter({ hasText: /جدة/ });
    const otherRows = page.locator('[data-testid="calendar-row"]').filter({ hasNotText: /جدة/ });
    expect(await jeddahRows.count()).toBeGreaterThan(0);
    await expect(jeddahRows.first()).toContainText(TYPE);
    expect(await jeddahRows.locator('[data-testid="restr-mark"]').count()).toBe(0);
    expect(await otherRows.locator(`[data-testid="restr-mark"][data-night="${t}"]`).count()).toBeGreaterThan(0);
    // one restricted night = one column: a mark must not slide sideways in a row whose stay bar occupies other cells
    const xs = await page.locator('[data-testid="restr-mark"]').evaluateAll((els) => els.map((e) => Math.round(e.getBoundingClientRect().x)));
    expect(xs.length).toBeGreaterThan(1);
    expect(new Set(xs).size).toBe(1);
    await otherRows.locator(`[data-testid="restr-mark"][data-night="${t}"]`).first().scrollIntoViewIfNeeded();
    await expect(page.getByTestId("restr-legend")).toContainText("إيقاف بيع");
    await shot(page, testInfo.project.name, "rooms-calendar-all-branches-marks");
    // the same-name rows of both branches in one view: branch A's last row (restricted) above Jeddah's first row (not)
    await page.setViewportSize({ width: 1366, height: 1500 });
    await jeddahRows.first().evaluate((el) => el.scrollIntoView({ block: "center" }));
    await page.screenshot({ path: `${SHOT_DIR}/0158-rooms-calendar-all-branches-both-branches-${testInfo.project.name}.png` });
  });

  test("RA02 the supervisor's calendar still carries no marks (read is the owner's or manager's)", async ({ page, loginAs }) => {
    await loginAs("supervisor");
    await page.goto("/#/staff/rooms?view=calendar", { waitUntil: "networkidle" });
    await expect(page.getByTestId("reservation-calendar")).toBeVisible();
    expect(await page.locator('[data-testid="restr-mark"]').count()).toBe(0);
  });
});

test.describe("stay restriction marks in the all-branches calendar at 390 px (demo build, synthetic)", () => {
  test.use({ viewport: { width: 390, height: 844 } });
  test("RA03 the owner's all-branches calendar shows the mark at phone width", async ({ page, loginAs, go }) => {
    const t = riyadhToday();
    await loginAs("owner");
    await setRestriction(page, go, t, { ss: true });
    await page.goto("/#/staff/rooms?view=calendar", { waitUntil: "networkidle" });
    await page.locator('select[aria-label="الفرع النشط"]').first().selectOption({ label: "جميع الفروع" });
    await expect(page.locator(`[data-testid="restr-mark"][data-night="${t}"]`).first()).toBeVisible({ timeout: 10_000 });
    await page.locator(`[data-testid="restr-mark"][data-night="${t}"]`).first().scrollIntoViewIfNeeded();
    await page.screenshot({ path: `${SHOT_DIR}/0158-rooms-calendar-all-branches-marks-390.png` });
    // the legend wraps inside the screen width at 390: no horizontal page overflow, every chip inside the viewport
    const lg = page.getByTestId("restr-legend");
    await lg.scrollIntoViewIfNeeded();
    const box = await lg.boundingBox();
    expect(box!.x).toBeGreaterThanOrEqual(0);
    expect(box!.x + box!.width).toBeLessThanOrEqual(390 + 1);
    await page.screenshot({ path: `${SHOT_DIR}/0158-rooms-calendar-legend-390.png` });
  });
});
