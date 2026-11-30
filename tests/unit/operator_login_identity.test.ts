import { describe, it, expect, beforeEach } from "vitest";
import { readLoginIdentity } from "../../src/lib/loginIdentity";
import { enterOperatorHotel, leaveOperatorHotel } from "../../src/lib/operatorEntry";

const ORG = "00000000-0000-0000-0000-000000000001";
const SYS = { id: "s1", organization_id: ORG, role: "owner", is_active: false, full_name: "إدارة النظام" };
const PERMS = { allowed: ["a.read"], full: ["a.read"], sees_money: true, page_access: { mode: "legacy", pages: {}, revision: 0, home_page: null, sensitive: [] } };
function client(o: { operator: string | null; profile: unknown; calls?: string[] }) {
  return { rpc: async (fn: string) => {
    o.calls?.push(fn);
    if (fn === "fn_platform_operator_id") return { data: o.operator, error: null };
    if (fn === "fn_my_profile") return { data: o.profile, error: null };
    if (fn === "fn_my_permissions") return { data: PERMS, error: null };
    return { data: null, error: null };
  } } as never;
}
beforeEach(() => leaveOperatorHotel());

describe("login identity for an operator (0167)", () => {
  it("OE15 no entry: operator, no hotel profile, and the hotel profile is not even read", async () => {
    const calls: string[] = [];
    const r = await readLoginIdentity(client({ operator: "op1", profile: SYS, calls }), "u1");
    expect(r.operator).toBe(true); expect(r.profile).toBeNull(); expect(calls).not.toContain("fn_my_profile");
  });
  it("OE16 entered: the hotel system profile is the acting profile (shown active although its row is inactive by design) with the owner permissions", async () => {
    await enterOperatorHotel(ORG, "u1", async () => ({ data: { ok: true }, error: null }));
    const r = await readLoginIdentity(client({ operator: "op1", profile: SYS }), "u1");
    expect(r.operator).toBe(true); expect(r.profile?.id).toBe("s1"); expect(r.profile?.is_active).toBe(true);
    expect(r.permissions.allowed.has("a.read")).toBe(true);
  });
  it("OE17 entered but the database returns no profile (hotel gone, entry refused): no hotel profile, never a stale one", async () => {
    await enterOperatorHotel(ORG, "u1", async () => ({ data: { ok: true }, error: null }));
    const r = await readLoginIdentity(client({ operator: "op1", profile: null }), "u1");
    expect(r.profile).toBeNull(); expect(r.operator).toBe(true);
  });
  it("OE18 a deactivated operator (no operator id) with a leftover entry gets the ordinary path, not the hotel profile", async () => {
    await enterOperatorHotel(ORG, "u1", async () => ({ data: { ok: true }, error: null }));
    const r = await readLoginIdentity(client({ operator: null, profile: { ...SYS, is_active: false } }), "u1");
    expect(r.operator).toBe(false); expect(r.permissions.allowed.size).toBe(0);
  });
});
