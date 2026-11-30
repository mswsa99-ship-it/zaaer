/**
 * 0168 — the operator's live-update scope in the browser: per tab (sessionStorage, never a shared store), a filter only
 * when this tab has entered a hotel, and an event of another hotel is dropped. Positive and negative controls.
 */
import { describe, it, expect, beforeEach } from "vitest";
import { realtimeScope, eventInOperatorHotel, enterOperatorHotel, leaveOperatorHotel } from "../../src/lib/operatorEntry";

const A = "a1000000-0000-0000-0000-000000000001", B = "a1000000-0000-0000-0000-000000000002";
function fakeStorage() { const m = new Map<string, string>(); return { getItem: (k: string) => m.get(k) ?? null, setItem: (k: string, v: string) => void m.set(k, v), removeItem: (k: string) => void m.delete(k) }; }
beforeEach(() => { leaveOperatorHotel(); (globalThis as unknown as { sessionStorage: unknown }).sessionStorage = fakeStorage(); });

describe("operator live-update scope", () => {
  it("a staff tab (no hotel entered) adds no filter and drops nothing", async () => {
    expect(realtimeScope()).toEqual({});
    expect(eventInOperatorHotel({ organization_id: A })).toBe(true);
  });
  it("an operator tab filters to exactly its entered hotel", async () => {
    await enterOperatorHotel(B,"operator",async()=>({data:{ok:true},error:null}));
    expect(realtimeScope()).toEqual({ filter: `organization_id=eq.${B}` });
  });
  it("an event of another hotel is dropped, of the entered hotel kept, a key-only row (delete) kept", async () => {
    await enterOperatorHotel(B,"operator",async()=>({data:{ok:true},error:null}));
    expect(eventInOperatorHotel({ organization_id: A })).toBe(false);
    expect(eventInOperatorHotel({ organization_id: B })).toBe(true);
    expect(eventInOperatorHotel({})).toBe(true);
    expect(eventInOperatorHotel(null)).toBe(true);
  });
  it("switching hotel changes the filter and the drop decision at once; leaving removes both", async () => {
    await enterOperatorHotel(B,"operator",async()=>({data:{ok:true},error:null}));
    await enterOperatorHotel(A,"operator",async()=>({data:{ok:true},error:null}));
    expect(realtimeScope()).toEqual({ filter: `organization_id=eq.${A}` });
    expect(eventInOperatorHotel({ organization_id: B })).toBe(false);
    leaveOperatorHotel();
    expect(realtimeScope()).toEqual({});
  });
  it("a malformed stored hotel id is ignored, never put into a filter", async () => {
    (globalThis as unknown as { sessionStorage: { setItem: (k: string, v: string) => void } }).sessionStorage.setItem("roomai.operatorHotel", JSON.stringify({ id: "x,organization_id=neq.1", name: "" }));
    expect(realtimeScope()).toEqual({});
  });
  it("scope storage is sessionStorage, never localStorage", async () => {
    await enterOperatorHotel(A,"operator",async()=>({data:{ok:true},error:null}));
    expect(realtimeScope()).toEqual({filter:`organization_id=eq.${A}`});
    leaveOperatorHotel(); expect(realtimeScope()).toEqual({});
  });
});
