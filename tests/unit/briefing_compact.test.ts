import { describe, it, expect } from "vitest";
import { compactBriefing } from "../../src/lib/briefingCompact";
type It = Parameters<typeof compactBriefing>[0][number];
const it_ = (o: Partial<It> & { level: It["level"] }): It => ({ text: "x", ...o });
describe("compact home briefing keeps the caveats of the full one", () => {
  it("hot lines only: shown, no caveat", () => {
    const r = compactBriefing([it_({ level: "critical" }), it_({ level: "warning" }), it_({ level: "info" })]);
    expect(r).toMatchObject({ show: true, critical: 1, stale: false, unavailable: 0 });
    expect(r.hot).toHaveLength(2);
  });
  it("a stale reading is flagged even when every line is marked stale, and the marker row is not a hot line", () => {
    const r = compactBriefing([it_({ level: "warning", key: "stale_reading" }), it_({ level: "critical", stale: true })]);
    expect(r.stale).toBe(true);
    expect(r.hot).toHaveLength(1);
  });
  it("stale or unavailable with NO hot line still shows (no silence)", () => {
    expect(compactBriefing([it_({ level: "info", key: "stale_reading" })])).toMatchObject({ show: true, stale: true });
    expect(compactBriefing([it_({ level: "info", horizon: "unavailable" })])).toMatchObject({ show: true, unavailable: 1 });
  });
  it("the real stale marker shape (horizon unavailable) is stale, NOT a missing input", () => {
    const r = compactBriefing([it_({ level: "info", horizon: "unavailable", key: "stale_reading" }), it_({ level: "critical", stale: true })]);
    expect(r).toMatchObject({ stale: true, unavailable: 0, show: true });
  });
  it("a genuinely missing check next to a stale reading is still counted", () => {
    expect(compactBriefing([it_({ level: "info", horizon: "unavailable", key: "stale_reading" }), it_({ level: "info", horizon: "unavailable", key: "time_unverified" })])).toMatchObject({ stale: true, unavailable: 1 });
  });
  it("nothing hot, fresh, nothing unavailable: hidden", () => {
    expect(compactBriefing([it_({ level: "info" })]).show).toBe(false);
    expect(compactBriefing([]).show).toBe(false);
  });
});
