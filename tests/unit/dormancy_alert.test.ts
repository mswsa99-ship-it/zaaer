import { describe, it, expect } from "vitest";
import { dormancyItems } from "../../src/lib/dormancy";
import { beforeAll } from "vitest";
import { vi } from "vitest";
import { DEMO_OPERATOR } from "../../src/demo/platform";
let client: ReturnType<typeof import("../../src/demo/client")["createDemoClient"]>;
const storage = () => { const m = new Map<string, string>(); return { getItem: (k: string) => m.get(k) ?? null, setItem: (k: string, v: string) => m.set(k, v), removeItem: (k: string) => m.delete(k) }; };
beforeAll(async () => { vi.stubGlobal("window", globalThis); vi.stubGlobal("localStorage", storage()); vi.stubGlobal("sessionStorage", storage()); const d = await import("../../src/demo/client"); client = d.createDemoClient(); });

const base = { id: "x", name_ar: "فندق" };
describe("dormant-account alert view (0169 client, alert only)", () => {
  it("DA01 lists review, attention and unknown rows; hides exempt, active and exited", () => {
    const rows = ["dormant_review_alert", "alert_only_over_10pct", "unknown:large_table_not_probed", "exempt_reservations", "exempt_financial", "exempt_activity", "exempt_old_account", "active_within_30d", "excluded_exited"].map((v, i) => ({ ...base, id: "r" + i, verdict: v }));
    const items = dormancyItems(rows);
    expect(items.map((i) => i.tone)).toEqual(["review", "attention", "unknown"]);
  });
  it("DA02 carries percent, steps done, missing steps in Arabic, contact and old status unknown by default", () => {
    const steps = { s01_hotel: true, s02_active_branch: false, s03_unit_type: true };
    const [it0] = dormancyItems([{ ...base, verdict: "alert_only_over_10pct", completion_pct: 20, steps, owner_email: "o@x.test", verdict_reasons: ["r"] }]);
    expect(it0.pct).toBe(20); expect(it0.stepsDone).toBe(2); expect(it0.missing).toEqual(["فرع بعد التسجيل"]); expect(it0.contact).toBe("o@x.test"); expect(it0.oldStatus).toBe("unknown");
  });
  it("DA03 has no action surface: the module exports only a pure list builder", async () => {
    const m = await import("../../src/lib/dormancy");
    expect(Object.keys(m).sort()).toEqual(["dormancyItems", "stepLabel"]);
  });
  it("DA04 the demo report: owner refused, operator gets rows with the 0169 shape, nothing is written", async () => {
    await client.auth.signInWithPassword({ email: "owner@demo.sa", password: "demo" });
    expect((await client.rpc("fn_platform_dormancy_report")).error).not.toBeNull();
    await client.auth.signInWithPassword({ email: DEMO_OPERATOR.email, password: "demo" });
    const before = JSON.stringify((await client.rpc("fn_platform_hotels")).data);
    const r = await client.rpc("fn_platform_dormancy_report");
    expect(r.error).toBeNull();
    for (const row of r.data) { expect(typeof row.completion_pct).toBe("number"); expect(Object.keys(row.steps).length).toBe(10); expect(String(row.verdict)).not.toMatch(/delet/); }
    expect(JSON.stringify((await client.rpc("fn_platform_hotels")).data)).toBe(before);
  });
  it("DA05 every 0169 reason string maps to Arabic; the old-account suffix and counter basis are kept; unknown text is shown as unclassified", async () => {
    const { dormancyItems: di } = await import("../../src/lib/dormancy");
    const rs = ["completion <=10%", "no login or data creation for 30 days", "none of the protected-activity exclusions apply", "ALERT ONLY: the operator decides; this function deletes nothing (old-account boundary not supplied: shown for review, not an exemption decision)", "over 10% of required content: never deleted, alert only", "estimated >200k rows without companion index", "counter reset by staff_login", "something new"];
    const [a] = di([{ ...base, verdict: "dormant_review_alert", completion_pct: 0, steps: {}, verdict_reasons: rs }]);
    expect(a.reasons.length).toBe(8);
    expect(a.reasons[3]).toContain("لم يُحدَّد حدّ الحسابات القديمة");
    expect(a.reasons[6]).toContain("staff_login");
    expect(a.reasons[7]).toBe("سبب غير مصنّف: something new");
    expect(a.reasons.slice(0, 6).some((x) => /[A-Za-z]/.test(x))).toBe(false);
    expect(a.reasons.join(" ")).not.toContain("11:18");
  });
});
