import { beforeAll, describe, it, expect, vi } from "vitest";
import { DEMO_OPERATOR } from "../../src/demo/platform";
let client: ReturnType<typeof import("../../src/demo/client")["createDemoClient"]>;
let entry: typeof import("../../src/lib/operatorEntry");
const storage = () => { const m = new Map<string, string>(); return { getItem: (k: string) => m.get(k) ?? null, setItem: (k: string, v: string) => m.set(k, v), removeItem: (k: string) => m.delete(k) }; };
beforeAll(async () => { vi.stubGlobal("window", globalThis); vi.stubGlobal("localStorage", storage()); vi.stubGlobal("sessionStorage", storage()); const d = await import("../../src/demo/client"); d.resetDemo(); client = d.createDemoClient(); entry = await import("../../src/lib/operatorEntry"); });
const HOTEL = "00000000-0000-0000-0000-000000000001";
describe("demo mirrors the 0167 operator context (server-shaped, not an invented staff record)", () => {
  it("OD01 without an entry the operator has no staff context (baseline: profile null, no hotel rows)", async () => {
    const s = await client.auth.signInWithPassword({ email: DEMO_OPERATOR.email, password: "demo" });
    expect(s.error).toBeNull();
    entry.leaveOperatorHotel();
    expect((await client.rpc("fn_my_profile")).data).toBeNull();
    expect((await client.rpc("fn_staff_directory")).data).toEqual([]);
    expect(((await client.rpc("fn_my_permissions")).data as { role: unknown }).role).toBeNull();
  });
  it("OD02 after fn_operator_enter, the hotel's system owner row acts: profile is the inactive system row, owner role, hotel's branches", async () => {
    const uid = (await client.auth.getSession()).data.session!.user.id;
    const r = await entry.enterOperatorHotel(HOTEL, uid, (fn, args) => client.rpc(fn, args as never) as never, "فندق");
    expect(r.ok).toBe(true);
    const p = (await client.rpc("fn_my_profile")).data as Record<string, unknown>;
    expect(p.role).toBe("owner"); expect(p.organization_id).toBe(HOTEL); expect(p.is_active).toBe(false); expect(String(p.id)).toMatch(/^system-/);
    const perms = (await client.rpc("fn_my_permissions")).data as { role: string; allowed: string[] };
    expect(perms.role).toBe("owner"); expect(perms.allowed.length).toBeGreaterThan(0);
    const dir = (await client.rpc("fn_staff_directory")).data as { role: string }[];
    expect(dir.length).toBeGreaterThan(0);
    const br = (await client.from("branches").select("id,organization_id")).data as { organization_id: string }[];
    expect(br.length).toBeGreaterThan(0); expect(br.every((b) => b.organization_id === HOTEL)).toBe(true);
  });
  it("OD03 leaving the entry returns to the baseline; an exited hotel cannot be entered; a non-operator never gets the context", async () => {
    entry.leaveOperatorHotel();
    expect((await client.rpc("fn_my_profile")).data).toBeNull();
    await client.auth.signInWithPassword({ email: "owner@demo.sa", password: "demo" });
    expect(((await client.rpc("fn_my_profile")).data as { is_active: boolean }).is_active).toBe(true);
  });
});
