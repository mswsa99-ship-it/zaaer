/**
 * 0158 (tranche 1): the demo client must teach the SAME override contract as migration 0158 r2 (fn_staff_create_reservation):
 * the restriction_override_reason KEY present (non-null) from a role without override rights is FORBIDDEN — even on a
 * clean stay with no violation — while an owner/manager's reason shorter than 3 characters lifts nothing and the normal
 * VALIDATION refusal fires. Direct rpc-level assertions, so the UI merely hiding the override cannot mask a mismatch.
 */
import { describe, it, expect, beforeAll, beforeEach } from "vitest";

type Client = ReturnType<typeof import("../../src/demo/client")["createDemoClient"]>;
let client: Client;
let resetDemo: () => void;
let BRANCH: string;
let CATEGORY: string;
let SOURCE: string;

const memStorage = () => {
  const m = new Map<string, string>();
  return { getItem: (k: string) => m.get(k) ?? null, setItem: (k: string, v: string) => void m.set(k, String(v)), removeItem: (k: string) => void m.delete(k), clear: () => m.clear(), key: () => null, length: 0 };
};
async function login(email: string) { await client.auth.signInWithPassword({ email, password: "demo" }); }
async function rpc<T = any>(fn: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await client.rpc(fn, args);
  if (error) throw new Error(error.message);
  return data as T;
}
const fut = (n: number) => { const d = new Date(); d.setUTCDate(d.getUTCDate() + n); return d.toISOString().slice(0, 10); };
const stay = (ci: number, co: number, extra: Record<string, unknown> = {}) => ({ p: { branch_id: BRANCH, category_id: CATEGORY, source_id: SOURCE, check_in: fut(ci), check_out: fut(co), guest_name: "ضيف اختبار", guest_phone: "0500000000", adults: 1, companions: 0, ...extra } });

beforeAll(async () => {
  (globalThis as any).window = globalThis;
  (globalThis as any).localStorage = memStorage();
  (globalThis as any).sessionStorage = memStorage();
  const mod = await import("../../src/demo/client");
  client = mod.createDemoClient();
  resetDemo = mod.resetDemo;
});

beforeEach(async () => {
  resetDemo();
  await login("owner@demo.sa");
  const b = await client.from("branches").select("id").order("name_ar").limit(1).maybeSingle();
  BRANCH = (b.data as any).id;
  const c = await client.from("room_categories").select("id").eq("branch_id", BRANCH).order("base_price_halalas").limit(1).maybeSingle();
  CATEGORY = (c.data as any).id;
  const s = await client.from("booking_sources").select("id, external_reference_required").eq("is_active", true);
  SOURCE = ((s.data as any[]).find((x) => !x.external_reference_required) ?? (s.data as any[])[0]).id;
  // stop sell on fut(1) for this type: a stay of fut(1)→fut(2) violates; fut(30)→fut(31) is clean
  await rpc("fn_rate_restrictions_set", { p: { branch_id: BRANCH, cells: [{ category_id: CATEGORY, night: fut(1) }], stop_sell: true } });
});

describe("0158 create-override contract (mirrors 0158 r2 SQL)", () => {
  it("a non-privileged caller sending the key is FORBIDDEN even on a CLEAN stay (never ignored)", async () => {
    await login("reception@demo.sa");
    await expect(rpc("fn_staff_create_reservation", stay(30, 31, { restriction_override_reason: "سبب مشروع" }))).rejects.toThrow("FORBIDDEN: restriction_override");
    // and on the violated stay the same FORBIDDEN fires (the key is refused before the rule check)
    await expect(rpc("fn_staff_create_reservation", stay(1, 2, { restriction_override_reason: "سبب مشروع" }))).rejects.toThrow("FORBIDDEN: restriction_override");
  });
  it("an owner/manager's reason shorter than 3 characters lifts nothing: the normal refusal fires", async () => {
    await login("manager@demo.sa");
    await expect(rpc("fn_staff_create_reservation", stay(1, 2, { restriction_override_reason: "لا" }))).rejects.toThrow("VALIDATION: restriction_stop_sell");
  });
  it("a non-privileged caller without the key stays bound by the normal refusal", async () => {
    await login("reception@demo.sa");
    await expect(rpc("fn_staff_create_reservation", stay(1, 2))).rejects.toThrow("VALIDATION: restriction_stop_sell");
  });
  it("an owner/manager with a valid reason overrides the violated stay", async () => {
    await login("manager@demo.sa");
    const r = await rpc<{ ok: boolean }>("fn_staff_create_reservation", stay(1, 2, { restriction_override_reason: "موافقة الإدارة على الحجز" }));
    expect(r.ok).toBe(true);
  });
});
