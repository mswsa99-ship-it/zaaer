import { describe, it, expect } from "vitest";
import { buildBriefing } from "../../supabase/functions/_shared/ops";

/**
 * Proposed by the AI/read-only/performance acceptance lane (2026-11-29). Covers the briefing's
 * uncertainty and coordination keys that had no test anywhere:
 *   no_summary, arrivals_departures_unavailable, units_summary_unavailable,
 *   overdue_unavailable, overstays_unavailable, maint_arrival, maint_later.
 * Assertions are by `key` (never by wording), so copy edits do not break them.
 * Ownership: integrator/UX to adopt; the lane does not write shared files.
 */

const DATE = "2026-10-22";
const TZ = "Asia/Riyadh";
const NOW = Date.parse(DATE + "T09:00:00Z");
const GEN = DATE + "T08:00:00Z";

const quietSummary = {
  date: DATE,
  units: { active: 10, occupied: 6, reserved: 1, ready: 2, dirty: 0, maintenance: 0, out_of_service: 0 },
  occupancy_pct: 60,
  arrivals: { expected: 0, arrived: 0, pending_identity: 0, unpaid: 0, overdue: 0 },
  departures: { expected: 0, done: 0, overstay: 0, with_balance: 0 },
  housekeeping: { open: 0, in_progress: 0, completed_today: 0, unassigned: 0 },
  finance: { received_today: 0, refunded_today: 0, deposits_held: 0, outstanding_in_house: 0, deposit_to_settle_after_checkout: 0 },
  tickets_open: 0,
};
const quietCtx = {
  generated_at: GEN,
  summary: quietSummary,
  arrivals: [], departures: [], overstays: [], overdue_arrivals: [],
  units_needing_attention: [], open_tasks: [], in_house_with_balance: [], checked_out_with_deposit: [],
};
const keys = (ctx: unknown) => buildBriefing(ctx as Record<string, never>, NOW, TZ).items.map((i) => i.key);
const brief = (ctx: unknown) => buildBriefing(ctx as Record<string, never>, NOW, TZ);

describe("briefing uncertainty: missing input is reported, never read as a quiet day", () => {
  it("no_summary: no context at all yields the no_summary warning and no calm headline", () => {
    const b = brief({ generated_at: GEN });
    expect(b.items.some((i) => i.key === "no_summary" && i.level === "warning")).toBe(true);
    expect(b.headline).not.toContain("هادئ");
  });
  it("every unavailable item carries its own evidence line (why)", () => {
    const b = brief({ generated_at: GEN });
    for (const i of b.items.filter((x) => x.horizon === "unavailable" || x.key === "no_summary")) expect(i.why ?? "").toMatch(/الدليل/);
  });
  it("arrivals_departures_unavailable: summary without arrivals/departures sets the key", () => {
    const { arrivals, departures, ...rest } = quietCtx.summary as Record<string, unknown>;
    void arrivals; void departures;
    expect(keys({ ...quietCtx, summary: rest })).toContain("arrivals_departures_unavailable");
  });
  it("units_summary_unavailable: summary without units sets the key and shows no occupancy", () => {
    const { units, occupancy_pct, ...rest } = quietCtx.summary as Record<string, unknown>;
    void units; void occupancy_pct;
    const b = brief({ ...quietCtx, summary: rest });
    expect(b.items.some((i) => i.key === "units_summary_unavailable")).toBe(true);
    expect(b.items.some((i) => i.text.startsWith("الإشغال"))).toBe(false);   // no occupancy sentence, only the unavailable notice
  });
  it("overdue_unavailable: an undelivered overdue list sets the key", () => {
    const { overdue_arrivals, ...rest } = quietCtx as Record<string, unknown>;
    void overdue_arrivals;
    expect(keys(rest)).toContain("overdue_unavailable");
  });
  it("overstays_unavailable: an undelivered overstays list sets the key", () => {
    const { overstays, ...rest } = quietCtx as Record<string, unknown>;
    void overstays;
    expect(keys(rest)).toContain("overstays_unavailable");
  });
});

describe("briefing coordination: maintenance versus arrivals", () => {
  it("maint_arrival: an arrival today on a unit in maintenance is critical, in the coordination area, and NOT duplicated as arrival_not_ready", () => {
    const b = brief({ ...quietCtx, units_needing_attention: [{ room: "105", status: "maintenance", cleanliness: "clean", open_tasks: 1, next_arrival: DATE }] });
    const item = b.items.find((i) => i.key === "maint_arrival");
    expect(item?.level).toBe("critical");
    expect(item?.area).toBe("coordination");
    expect(b.items.some((i) => i.key === "arrival_not_ready" && i.entities?.includes("105"))).toBe(false);
  });
  it("maint_later: a maintenance unit with a LATER arrival is an upcoming info item with the date, not a today alert", () => {
    const b = brief({ ...quietCtx, units_needing_attention: [{ room: "106", status: "maintenance", cleanliness: "clean", open_tasks: 0, next_arrival: "2026-10-25" }] });
    const item = b.items.find((i) => i.key === "maint_later");
    expect(item?.level).toBe("info");
    expect(item?.horizon).toBe("upcoming");
    expect(item?.text).toContain("2026-10-25");
    expect(b.items.some((i) => i.key === "maint_arrival")).toBe(false);
  });
  it("a non-maintenance unit that is not ready with an arrival today stays arrival_not_ready (regression guard for the split)", () => {
    const b = brief({ ...quietCtx, units_needing_attention: [{ room: "107", status: "occupied", cleanliness: "dirty", open_tasks: 0, next_arrival: DATE }] });
    expect(b.items.some((i) => i.key === "arrival_not_ready" && i.entities?.includes("107"))).toBe(true);
    expect(b.items.some((i) => i.key === "maint_arrival")).toBe(false);
  });
});
