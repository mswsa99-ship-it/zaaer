import { defineConfig, devices } from "@playwright/test";

/**
 * End-to-end suite — runs against the DEMO build (dist-demo), which is the production UI
 * wired to the in-browser backend (src/demo). Every test gets a fresh browser context, so
 * each one starts from the seeded store (localStorage is per context). No network, no keys.
 *
 *   npm run build:demo && npm run e2e
 *
 * PW_CHROMIUM=/path/to/chrome overrides the browser binary (useful on machines where the
 * Playwright-managed download is not allowed).
 */
const PORT = Number(process.env.E2E_PORT || 4174);
const executablePath = process.env.PW_CHROMIUM;
const chromiumLaunch = executablePath ? { executablePath } : {};
// Exercise screen interactions on both engines, without tripling every desktop-only suite.
const crossBrowserScreens = /(browser-coverage|cross_browser|keybox_three_states|self-hosted-fonts|smoke|guest-reception|housekeeping|staff-reservation|invoices)\.spec\.ts/;

export default defineConfig({
  testDir: "tests/e2e",
  timeout: 90_000,
  expect: { timeout: 10_000 },
  fullyParallel: true,
  workers: process.env.CI ? 2 : 3,
  retries: process.env.CI ? 1 : 0,
  forbidOnly: !!process.env.CI,
  // "github": a failing test becomes an annotation on the run page (file, line, error) — readable without the job log
  // json: the run's results for the test log (decision 56, scripts/test-log.mjs)
  reporter: [
    ...(process.env.CI ? [["list"], ["github"], ["html", { open: "never", outputFolder: "playwright-report" }]] as const : [["list"]] as const),
    ["json", { outputFile: `${process.env.VERIFY_OUT || "verify-results"}/e2e.json` }],
  ],
  outputDir: "test-results",
  use: {
    baseURL: `http://localhost:${PORT}`,
    locale: "ar-SA",
    timezoneId: "Asia/Riyadh",
    viewport: { width: 1366, height: 900 },
    trace: "retain-on-failure",
    screenshot: "only-on-failure",
    video: "off",
  },
  webServer: {
    command: `npx vite preview --outDir dist-demo --port ${PORT} --strictPort`,
    url: `http://localhost:${PORT}/`,
    reuseExistingServer: !process.env.CI,
    timeout: 60_000,
  },
  projects: [
    { name: "desktop", use: { ...devices["Desktop Chrome"], viewport: { width: 1366, height: 900 }, launchOptions: chromiumLaunch } },
    // Housekeeping and the guest reception are used on phones: run those specs at phone width too.
    { name: "mobile", use: { ...devices["Pixel 7"], launchOptions: chromiumLaunch }, testMatch: /(housekeeping|guest-reception|smoke|new-release-coverage-tables|menu-grouping|negative_values)\.spec\.ts/ },
    // Playwright WebKit is Safari-engine coverage, not a physical iPhone/Safari run.
    { name: "firefox", use: { ...devices["Desktop Firefox"] }, testMatch: crossBrowserScreens },
    { name: "webkit", use: { ...devices["Desktop Safari"] }, testMatch: crossBrowserScreens },
    // Safari-engine run of the assistant-dock specs, with an end-of-test screenshot kept as pixel evidence (decision: dock qualification).
    { name: "webkit-dock", use: { ...devices["Desktop Safari"], screenshot: "on" }, testMatch: /(assistant_dock|mobile_assistant_motion)\.spec\.ts/ },
  ],
});
