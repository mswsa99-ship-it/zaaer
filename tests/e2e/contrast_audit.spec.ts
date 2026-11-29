/**
 * Global contrast audit (user rule: high contrast everywhere, day and night).
 * Walks every text-bearing element on the key operational screens in both themes and asserts
 * WCAG AA computed contrast (4.5:1 normal text, 3:1 large). Reports every failing pair with a
 * sample of its text so a failure names the exact colour pair and where it appears.
 * Scope: demo build, desktop width; engine-level. Physical-device checks stay in DEVICE-CHECKLIST.md.
 */
import { test, expect } from "./fixtures";

type Pair = { fg: string; bg: string; ratio: number; need: number; sample: string };

const walkScript = `(() => {
  const parse = (s) => {
    const m = s.match(/rgba?\\(([^)]+)\\)/);
    if (!m) return null;
    const [r, g, b, a] = m[1].split(",").map((x) => Number.parseFloat(x));
    return [r, g, b, a === undefined || Number.isNaN(a) ? 1 : a];
  };
  const channel = (x) => { const c = x / 255; return c <= 0.03928 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4); };
  const luminance = ([r, g, b]) => 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b);
  // Composite the translucent background stack (source-over) so an alert like a 50% red over the
  // page is measured as rendered, not as if the red were opaque.
  const effBg = (el) => {
    const layers = [];
    let n = el;
    while (n) {
      const c = parse(getComputedStyle(n).backgroundColor);
      if (c && c[3] > 0) { layers.push(c); if (c[3] >= 1) break; }
      n = n.parentElement;
    }
    if (!layers.length) return [255, 255, 255, 1];
    const base = layers[layers.length - 1];
    let acc = base[3] >= 1 ? [base[0], base[1], base[2]] : [base[0] * base[3] + 255 * (1 - base[3]), base[1] * base[3] + 255 * (1 - base[3]), base[2] * base[3] + 255 * (1 - base[3])];
    for (let i = layers.length - 2; i >= 0; i--) {
      const c = layers[i];
      acc = [c[0] * c[3] + acc[0] * (1 - c[3]), c[1] * c[3] + acc[1] * (1 - c[3]), c[2] * c[3] + acc[2] * (1 - c[3])];
    }
    return [Math.round(acc[0]), Math.round(acc[1]), Math.round(acc[2]), 1];
  };
  const ratio = (fg, bg) => {
    const la = luminance(fg); const lb = luminance(bg);
    return (Math.max(la, lb) + 0.05) / (Math.min(la, lb) + 0.05);
  };
  const seen = new Map();
  const els = document.body.querySelectorAll("*");
  for (const el of els) {
    const direct = [...el.childNodes].some((n) => n.nodeType === Node.TEXT_NODE && (n.textContent ?? "").trim());
    if (!direct) continue;
    const cs = getComputedStyle(el);
    if (cs.visibility === "hidden" || cs.display === "none") continue;
    const rect = el.getBoundingClientRect();
    if (rect.width === 0 || rect.height === 0) continue;
    const fg = parse(cs.color);
    if (!fg) continue;
    const bg = effBg(el);
    const px = Number.parseFloat(cs.fontSize);
    const large = px >= 24 || (px >= 18.66 && Number.parseFloat(cs.fontWeight) >= 700);
    const need = large ? 3 : 4.5;
    const r = ratio(fg, bg);
    const key = cs.color + " on rgb(" + bg[0] + "," + bg[1] + "," + bg[2] + ")";
    const prev = seen.get(key);
    if (!prev || r < prev.ratio) seen.set(key, { fg: cs.color, bg: "rgb(" + bg[0] + "," + bg[1] + "," + bg[2] + ")", ratio: r, need, sample: (el.textContent ?? "").trim().slice(0, 40) });
  }
  for (const input of document.querySelectorAll("input[placeholder], textarea[placeholder]")) {
    const cs = getComputedStyle(input, "::placeholder");
    const fg = parse(cs.color);
    if (!fg) continue;
    const bg = effBg(input);
    const r = ratio(fg, bg);
    const key = "placeholder " + cs.color + " on rgb(" + bg[0] + "," + bg[1] + "," + bg[2] + ")";
    const prev = seen.get(key);
    if (!prev || r < prev.ratio) seen.set(key, { fg: cs.color, bg: "rgb(" + bg[0] + "," + bg[1] + "," + bg[2] + ")", ratio: r, need: 4.5, sample: "placeholder: " + (input.getAttribute("placeholder") ?? "").slice(0, 30) });
  }
  return [...seen.values()];
})()`;

const staffScreens: { name: string; path: string; ready: (page: any) => Promise<void> }[] = [
  { name: "dashboard", path: "/staff/dashboard", ready: async (p) => p.locator("main").waitFor() },
  { name: "reservations", path: "/staff/reservations", ready: async (p) => p.locator("main").waitFor() },
  { name: "wizard", path: "/staff/reservations/new", ready: async (p) => p.locator("main input, main select, main button").first().waitFor() },
  { name: "rates", path: "/admin/rates", ready: async (p) => p.locator("main").waitFor() },
  { name: "availability", path: "/admin/availability", ready: async (p) => p.locator("main").waitFor() },
  { name: "review", path: "/admin/review", ready: async (p) => p.locator("main").waitFor() },
];

test.describe("global contrast audit, day and night", () => {
  test("staff screens keep AA contrast in both themes", async ({ page, loginAs, go }, testInfo) => {
    await loginAs("owner");
    const report: string[] = [];
    const failures: string[] = [];
    for (const screen of staffScreens) {
      await go(screen.path);
      await screen.ready(page);
      await page.waitForTimeout(300);
      for (const theme of ["light", "dark"] as const) {
        await page.evaluate((t) => { document.documentElement.dataset.theme = t; }, theme);
        await page.waitForTimeout(150);
        const pairs = (await page.evaluate(walkScript)) as Pair[];
        const bad = pairs.filter((v) => v.ratio < v.need).sort((a, b) => a.ratio - b.ratio);
        report.push(`== ${screen.name} (${screen.path}) ${theme}: ${pairs.length} pairs, ${bad.length} failing`);
        for (const v of bad) {
          const line = `${screen.name}/${theme}: ${v.ratio.toFixed(2)}:1 < ${v.need}:1 — ${v.fg} on ${v.bg} — «${v.sample}»`;
          report.push("  " + line);
          failures.push(line);
        }
        await page.screenshot({ path: testInfo.outputPath(`contrast-${screen.name}-${theme}.png`) });
      }
    }
    await testInfo.attach("contrast-audit-report", { body: report.join("\n"), contentType: "text/plain" });
    console.info("contrast audit:\n" + report.join("\n"));
    expect(failures).toEqual([]);
  });

  test("guest lookup page keeps AA contrast in both themes", async ({ page, go }, testInfo) => {
    await go("/booking/lookup");
    await page.getByPlaceholder("05xxxxxxxx").waitFor();
    const report: string[] = [];
    const failures: string[] = [];
    for (const theme of ["light", "dark"] as const) {
      await page.evaluate((t) => { document.documentElement.dataset.theme = t; }, theme);
      await page.waitForTimeout(150);
      const pairs = (await page.evaluate(walkScript)) as Pair[];
      const bad = pairs.filter((v) => v.ratio < v.need).sort((a, b) => a.ratio - b.ratio);
      report.push(`== guest-lookup ${theme}: ${pairs.length} pairs, ${bad.length} failing`);
      for (const v of bad) {
        const line = `guest/${theme}: ${v.ratio.toFixed(2)}:1 < ${v.need}:1 — ${v.fg} on ${v.bg} — «${v.sample}»`;
        report.push("  " + line);
        failures.push(line);
      }
      await page.screenshot({ path: testInfo.outputPath(`contrast-guest-${theme}.png`) });
    }
    await testInfo.attach("contrast-audit-guest", { body: report.join("\n"), contentType: "text/plain" });
    console.info("guest contrast audit:\n" + report.join("\n"));
    expect(failures).toEqual([]);
  });
});
