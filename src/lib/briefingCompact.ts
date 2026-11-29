import type { Briefing } from "./api";

type Item = Briefing["items"][number];
export interface CompactBriefing { hot: Item[]; critical: number; stale: boolean; unavailable: number; show: boolean }

/** What the unified home shows of the briefing. The hot lines stay; the caveats the full briefing carries (a stale reading, a check whose input never arrived)
 *  are never dropped, so a critical line cannot read as today's state when the reading is old, and a missing check is not silence. */
export function compactBriefing(items: Item[]): CompactBriefing {
  const stale = items.some((i) => i.key === "stale_reading" || i.stale === true);
  const unavailable = items.filter((i) => i.horizon === "unavailable" && i.key !== "stale_reading").length   // the stale marker is carried with horizon "unavailable" but its input DID arrive: it is old, not missing;
  const hot = items.filter((i) => i.level !== "info" && i.key !== "stale_reading");
  return { hot, critical: hot.filter((i) => i.level === "critical").length, stale, unavailable, show: hot.length > 0 || stale || unavailable > 0 };
}
