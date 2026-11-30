import { describe, it, expect, beforeEach } from "vitest";
import { bearerUser, enterOperatorHotel, leaveOperatorHotel, operatorHeaders, operatorHotel, operatorHotelName, operatorNeedsPlatform, recheckStillCurrent } from "../../src/lib/operatorEntry";

const ORG = "00000000-0000-0000-0000-000000000002";
const jwt = (sub: string) => "Bearer a." + btoa(JSON.stringify({ sub })).replace(/=+$/, "") + ".c";
const ok = async () => ({ data: { ok: true }, error: null });
const refused = async () => ({ data: null, error: { message: "FORBIDDEN: platform operator required" } });
beforeEach(() => { leaveOperatorHotel(); });

describe("operator hotel entry (0167 client)", () => {
  it("OE01 no header before any entry", () => { expect(operatorHeaders("u1")).toEqual({}); expect(operatorHotel()).toBeNull(); });
  it("OE02 a refused entry call sets no header", async () => {
    const r = await enterOperatorHotel(ORG, "u1", refused);
    expect(r.ok).toBe(false); expect(operatorHeaders("u1")).toEqual({});
  });
  it("OE03 a successful entry sets the header for that user only; a different signed-in user ends it", async () => {
    expect((await enterOperatorHotel(ORG, "u1", ok)).ok).toBe(true);
    expect(operatorHeaders("u1")).toEqual({ "x-operator-hotel": ORG });
    expect(operatorHeaders("u2")).toEqual({});
    expect(operatorHeaders("u1")).toEqual({});   // the other user cleared the entry: it does not come back
  });
  it("OE04 requests with no readable user (anon key, token refresh) carry no header and do NOT end the entry", async () => {
    await enterOperatorHotel(ORG, "u1", ok, "Hotel A");
    expect(operatorHeaders(null)).toEqual({});
    expect(operatorHotel()).toBe(ORG);
    expect(operatorHeaders("u1")).toEqual({ "x-operator-hotel": ORG });
  });
  it("OE04b explicit leave clears it, and a request after it carries no header", async () => {
    await enterOperatorHotel(ORG, "u1", ok); leaveOperatorHotel();
    expect(operatorHeaders("u1")).toEqual({}); expect(operatorHotel()).toBeNull();
  });
  it("OE05 a malformed hotel id is refused before any call", async () => {
    let called = false;
    const r = await enterOperatorHotel("not-a-uuid", "u1", async () => { called = true; return { data: { ok: true }, error: null }; });
    expect(r.ok).toBe(false); expect(called).toBe(false);
  });
  it("OE06 a switch replaces the hotel and its name; a failed switch leaves NO hotel (never the old one displayed)", async () => {
    const ORG2 = "00000000-0000-0000-0000-000000000003";
    await enterOperatorHotel(ORG, "u1", ok, "A");
    await enterOperatorHotel(ORG2, "u1", ok, "B"); expect(operatorHotel()).toBe(ORG2); expect(operatorHotelName()).toBe("B");
    await enterOperatorHotel(ORG, "u1", refused, "A");
    expect(operatorHotel()).toBeNull(); expect(operatorHotelName()).toBeNull(); expect(operatorHeaders("u1")).toEqual({});
  });
  it("OE08 out-of-order completions: the slow earlier entry cannot overwrite the later one, nor revive after leave", async () => {
    const ORG2 = "00000000-0000-0000-0000-000000000003";
    let release!: () => void; const gate = new Promise<void>((r) => { release = r; });
    const slow = async () => { await gate; return { data: { ok: true }, error: null }; };
    const a = enterOperatorHotel(ORG, "u1", slow, "A");
    const b = await enterOperatorHotel(ORG2, "u1", ok, "B");
    release(); const ra = await a;
    expect(b.ok).toBe(true); expect(ra.ok).toBe(false); expect(operatorHotel()).toBe(ORG2);
    const c = enterOperatorHotel(ORG, "u1", slow, "A"); leaveOperatorHotel(); release(); await c;
    expect(operatorHotel()).toBeNull();
  });
  it("OE07 the user id comes from the request's bearer token; the anon key has none", () => {
    expect(bearerUser(jwt("u1"))).toBe("u1"); expect(bearerUser(null)).toBeNull(); expect(bearerUser("Bearer abc")).toBeNull();
  });
  it("OE11 route decision: operator, no staff profile, no entry goes to /platform; real staff without entry, an entered operator, the platform page and signed-out do not", () => {
    const base = { platform: false, signedIn: true, identityError: false, isPlatformOperator: true, hasProfile: false, entry: null as string | null };
    expect(operatorNeedsPlatform(base)).toBe(true);                                 // after leave, or a failed switch then Back
    expect(operatorNeedsPlatform({ ...base, hasProfile: true })).toBe(false);       // the operator who is also staff keeps their own pages
    expect(operatorNeedsPlatform({ ...base, entry: ORG })).toBe(false);             // inside a hotel
    expect(operatorNeedsPlatform({ ...base, platform: true })).toBe(false);
    expect(operatorNeedsPlatform({ ...base, isPlatformOperator: false })).toBe(false);
    expect(operatorNeedsPlatform({ ...base, signedIn: false })).toBe(false);
  });
  it("OE19 a recheck that started in hotel A is not current after a switch to B, a newer profile load, or sign-out; unchanged context stays current", () => {
    const snap = { org: ORG, token: 3 };
    expect(recheckStillCurrent(snap, { org: ORG, token: 3, signedIn: true })).toBe(true);
    expect(recheckStillCurrent(snap, { org: "00000000-0000-0000-0000-000000000003", token: 3, signedIn: true })).toBe(false);
    expect(recheckStillCurrent(snap, { org: ORG, token: 4, signedIn: true })).toBe(false);
    expect(recheckStillCurrent(snap, { org: ORG, token: 3, signedIn: false })).toBe(false);
    expect(recheckStillCurrent(snap, { org: null, token: 3, signedIn: true })).toBe(false);
  });
});
