import { describe, it, expect, vi } from "vitest";
import { readdirSync, readFileSync, statSync } from "node:fs";
import { join } from "node:path";
import { resyncOnSubscribed } from "../../src/lib/realtimeResync";

describe("realtime resync", () => {
  it("re-reads on every SUBSCRIBED (first subscribe and each reconnect) and on nothing else", () => {
    const reload = vi.fn(); const cb = resyncOnSubscribed(reload);
    cb("SUBSCRIBED"); expect(reload).toHaveBeenCalledTimes(1);
    for (const s of ["CHANNEL_ERROR", "TIMED_OUT", "CLOSED"]) cb(s);
    expect(reload).toHaveBeenCalledTimes(1);
    cb("SUBSCRIBED"); expect(reload).toHaveBeenCalledTimes(2);
  });
  it("no page subscribes to realtime_deletes without the resync callback", () => {
    const files: string[] = [];
    const walk = (d: string) => { for (const n of readdirSync(d)) { const p = join(d, n); if (statSync(p).isDirectory()) walk(p); else if (/\.(ts|tsx)$/.test(n)) files.push(p); } };
    walk("src");
    const bad = files.filter((f) => { const s = readFileSync(f, "utf8"); return s.includes("realtime_deletes") && /\.subscribe\(\s*\)/.test(s); });
    expect(bad).toEqual([]);
    const withSub = files.filter((f) => readFileSync(f, "utf8").includes("realtime_deletes") && readFileSync(f, "utf8").includes(".subscribe("));
    expect(withSub.length).toBe(11);
    // call sites, not files: every .subscribe( in these files carries the resync callback as its argument
    let calls = 0, wired = 0;
    for (const f of withSub) { const t = readFileSync(f, "utf8"); calls += (t.match(/\.subscribe\(/g) ?? []).length; wired += (t.match(/\.subscribe\(resyncOnSubscribed\(/g) ?? []).length; }
    expect(calls).toBe(11);
    expect(wired).toBe(calls);
  });
});
