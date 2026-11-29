/**
 * Shared Playwright fixtures for the demo build.
 *
 * - `page` is extended so that any uncaught page error or console.error fails the test
 *   (a UI that "works" while throwing in the console is not stable).
 * - `go(path)` navigates the HashRouter app (the demo build uses hash routes).
 * - `loginAs(role)` uses the demo one-click accounts on /staff/login.
 * - `openAssistant()` signs in as a supervisor (once per test) and opens a fresh chat on /admin/assistant — the same
 *   assistant guests reach on WhatsApp (the website itself only shows the branch's WhatsApp QR code).
 * - `ask(question)` sends a message in that chat and returns the last reply.
 */
import { test as base, expect, type Page } from "@playwright/test";

export type DemoRole = "owner" | "manager" | "supervisor" | "finance" | "housekeeping";

export const ROLE_BUTTON: Record<DemoRole, string> = {
  owner: "المالك — كل الصلاحيات",
  manager: "مدير الفرع",
  supervisor: "مشرف الاستقبال",
  finance: "المالية",
  housekeeping: "خدمة الغرف (صلاحيات محدودة)",
};

const IGNORED_CONSOLE = /favicon|fonts\.g(oogleapis|static)|ERR_TUNNEL|net::ERR|Download the React DevTools|third-party cookie/i;

export const test = base.extend<{ errors: string[]; go: (path: string) => Promise<void>; loginAs: (role: DemoRole) => Promise<void>; openAssistant: () => Promise<void>; ask: (q: string) => Promise<string> }>({
  errors: async ({ page }, use) => {
    const errors: string[] = [];
    page.on("pageerror", (e) => errors.push(`pageerror: ${e.message}`));
    page.on("console", (m) => {
      if (m.type() === "error" && !IGNORED_CONSOLE.test(m.text())) errors.push(`console.error: ${m.text().slice(0, 300)}`);
    });
    await use(errors);
    expect(errors, "no uncaught page errors / console errors").toEqual([]);
  },
  go: async ({ page }, use) => {
    await use(async (path: string) => {
      await page.goto(`/#${path}`, { waitUntil: "networkidle" });
      await page.waitForTimeout(250);
    });
  },
  loginAs: async ({ page }, use) => {
    await use(async (role: DemoRole) => {
      await page.goto("/#/staff/login", { waitUntil: "networkidle" });
      await page.getByRole("button", { name: ROLE_BUTTON[role] }).click();
      await page.waitForURL(/#\/(staff|admin)\//, { timeout: 15_000 });
      await page.waitForTimeout(300);
    });
  },
  openAssistant: async ({ page, loginAs }, use) => {
    let signedIn = false;
    await use(async () => {
      if (!signedIn) { await loginAs("supervisor"); signedIn = true; }
      await page.goto("/#/admin/assistant?new=1", { waitUntil: "networkidle" });
      await page.waitForTimeout(250);
    });
  },
  ask: async ({ page }, use) => {
    await use(async (q: string) => {
      const input = page.getByPlaceholder(/اكتب سؤالك|اكتب لموظف/).first();
      const bubbles = page.locator("div.whitespace-pre-line");
      const before = await bubbles.count();
      await input.fill(q);
      await input.press("Enter");
      // guest bubble + assistant reply
      await expect.poll(() => bubbles.count(), { timeout: 15_000 }).toBeGreaterThanOrEqual(before + 2);
      await expect(input).toBeEnabled({ timeout: 15_000 });
      const msgs = await bubbles.allInnerTexts();
      return msgs[msgs.length - 1] ?? "";
    });
  },
});

export { expect };

/** Opens the first reservation row link on the staff reservations list. */
export async function openFirstReservation(page: Page) {
  await page.goto("/#/staff/reservations", { waitUntil: "networkidle" });
  await openAllReservations(page);
  const link = page.locator("table a[href*='/staff/reservations/']").first();
  await expect(link).toBeVisible();
  await link.click();
  await page.waitForURL(/#\/staff\/reservations\/[0-9a-f-]+/);
  await page.waitForTimeout(400);
}

/** Creates a confirmed reservation through the UI and returns its detail URL. */
/** 6.4: the booking form has three steps. Moves forward to step `n` (2 = the guest, 3 = source and price); a step opens only when the one before is complete. */
export async function bookingNext(page: Page, times = 1) {
  for (let i = 0; i < times; i++) await page.getByRole("button", { name: "التالي" }).click();
}
/** From step 1 to step 3 (price) with invented guest data. */
export async function reachPrice(page: Page, name = "ضيف اختبار الأسعار", phone = "0501110077") {
  await bookingNext(page);
  await fillGuest(page, name, phone);
  await bookingNext(page);
}
export async function fillGuest(page: Page, name: string, phone: string) {
  await page.locator("div:has(> label:has-text('الاسم (مطلوب)')) input").first().fill(name);
  await page.getByPlaceholder("05xxxxxxxx").fill(phone);
}
export async function createReservation(page: Page, guestName: string, phone: string, opts: { pickRoom?: boolean } = {}) {
  await page.goto("/#/staff/reservations/new", { waitUntil: "networkidle" });
  await expect(page.getByRole("heading", { name: "حجز جديد", exact: true })).toBeVisible();
  if (opts.pickRoom !== false) {
    const roomSel = page.locator("select").filter({ has: page.locator("option:has-text('تخصيص لاحقًا')") });
    await expect(roomSel).toBeVisible();
    // A room is required by callers checking allocation. Do not silently
    // create an unassigned booking while async availability is still loading.
    await expect.poll(() => roomSel.locator("option").count()).toBeGreaterThan(1);
    await roomSel.selectOption({ index: 1 });
  }
  await bookingNext(page);                 // step 1 → 2
  await fillGuest(page, guestName, phone);
  await bookingNext(page);                 // step 2 → 3
  await page.getByRole("button", { name: "إنشاء الحجز" }).click();
  await page.waitForURL(/#\/staff\/reservations\/[0-9a-f-]+/, { timeout: 15_000 });
  await page.waitForTimeout(500);
  return page.url();
}

/** "‏١٬٢٣٤٫٥٠ ر.س.‏" → 1234.5  (ar-SA currency formatting uses Arabic-Indic digits). */
export function parseSar(text: string): number {
  const ascii = text
    .replace(/[٠-٩]/g, (d) => String("٠١٢٣٤٥٦٧٨٩".indexOf(d)))
    .replace(/[٬,]/g, "")
    .replace(/٫/g, ".");
  const m = ascii.match(/-?\d+(?:\.\d+)?/);
  return m ? Number(m[0]) : NaN;
}

/** Reads one cell of the finance grid (label → SAR amount as a number). */
export async function financeCell(page: Page, label: string): Promise<number> {
  // an amount box (AmountBox, B6): the label above, the value below in its own ltr line
  const el = page.locator(`div:has(> :is(p, span):text-is("${label}")) > :is(p, span)[dir=ltr]`).first();
  await expect(el).toBeVisible();
  return parseSar(await el.innerText());
}

/** 0053 (FRONT-03): «تسجيل المغادرة» asks first; before the departure date it asks about the nights left — here they
 *  stay paid («إبقاء الليالي مدفوعة») with a reason. Clicks the button in `scope` and answers the dialog. */
export async function checkOut(page: Page, scope = page.getByTestId("in-house")) {
  await scope.getByRole("button", { name: "تسجيل المغادرة" }).click();
  const dlg = page.getByRole("dialog");
  await dlg.getByRole("button", { name: "نعم، سجّل المغادرة" }).click();
  const early = dlg.getByTestId("early-departure");
  await Promise.race([dlg.waitFor({ state: "hidden" }), early.waitFor({ state: "visible" })]);
  if (await early.isVisible().catch(() => false)) {
    await dlg.getByTestId("early-keep").check();
    await dlg.locator("textarea").fill("مغادرة قبل الموعد (اختبار)");
    await dlg.getByRole("button", { name: "تأكيد المغادرة المبكرة" }).click();
    await expect(dlg).toBeHidden();
  }
}

/** The day / period picker: opens the control named `label`, walks to the month of `from`, taps the days, confirms (one day = that day only). */
export async function pickRange(page: Page, label: string, from: string, to: string = from) {
  await page.getByRole("button", { name: label, exact: true }).first().click();
  const dlg = page.getByRole("dialog", { name: label });
  const tap = async (day: string) => {
    for (let i = 0; i < 400; i++) {
      if (await dlg.locator(`[data-day="${day}"]`).count()) break;
      const shown = (await dlg.locator("[data-day]").first().getAttribute("data-day"))!;
      await dlg.getByRole("button", { name: day < shown ? "الشهر السابق" : "الشهر التالي" }).click();
    }
    await dlg.locator(`[data-day="${day}"]`).click();
  };
  await tap(from);
  if (to !== from) await tap(to);
  await dlg.getByRole("button", { name: "موافق" }).click();
}

/** The two-wheel time control named `label`: opens it, taps the hour (24h) and the minutes, confirms. */
export async function pickTime(page: Page, label: string, hhmm: string) {
  const [hh, mm] = hhmm.split(":").map(Number);
  await page.getByRole("button", { name: label }).first().click();
  const dlg = page.getByRole("dialog", { name: label });
  const h12 = hh % 12 === 0 ? 12 : hh % 12;
  await dlg.getByRole("listbox", { name: /الساعة/ }).getByRole("option", { name: new RegExp(`^${h12} ${hh < 12 ? "صباحًا" : "مساءً"}`) }).click();
  await dlg.getByRole("listbox", { name: /الدقائق/ }).getByRole("option", { name: String(mm).padStart(2, "0"), exact: true }).click();
  await dlg.getByRole("button", { name: "موافق" }).click();
}

/** The reservations list OPENS on «يحتاج إجراء» for roles that have a needs list (first view of the list). Specs that test the table ask for the full list with the same one tap a person uses. `go` stays neutral so direct-navigation specs still see the real first view. */
export async function openAllReservations(page: Page) {
  await expect(page.getByRole("heading", { name: "الحجوزات", exact: true })).toBeVisible();
  const all = page.getByTestId("res-quick-all");
  await expect(all.or(page.locator("table").first()).first()).toBeVisible();   // a role with no needs list opens on the table directly
  if (await all.count() && (await all.getAttribute("aria-pressed")) !== "true") await all.click();
  await expect(page.locator("table tbody tr").first().or(page.getByText(/لا توجد حجوزات|لا نتائج/).first())).toBeVisible();
}
