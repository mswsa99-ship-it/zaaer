import { describe, it, expect } from "vitest";
import { recheckEnteredOperator, type RecheckDeps } from "../../src/lib/operatorRecheck";

const A = "00000000-0000-0000-0000-00000000000a", B = "00000000-0000-0000-0000-00000000000b";
function defer<T>() { let resolve!: (v: T) => void; const promise = new Promise<T>((r) => { resolve = r; }); return { promise, resolve }; }
function world() {
  const w = { org: A as string | null, token: 1, signedIn: true, revoked: 0, gone: 0, perms: [] as string[], role: true, calls: [] as string[] };
  const deps = (rpc: RecheckDeps<string>["rpc"], load: () => Promise<string> = async () => "P-" + w.org): RecheckDeps<string> => ({
    rpc: (fn) => { w.calls.push(fn); return rpc(fn); }, loadPermissions: load,
    getOrg: () => w.org, getToken: () => w.token, isSignedIn: () => w.signedIn, hasRole: () => w.role,
    onRevoked: async () => { w.revoked++; w.signedIn = false; w.org = null; }, onHotelGone: () => { w.gone++; w.org = null; }, onPermissions: (p) => { w.perms.push(p); },
  });
  return { w, deps };
}
const ok = async () => ({ data: "x", error: null });

describe("entered-operator recheck against a changing context (0167)", () => {
  it("OE20 a healthy entered operator keeps the session and gets the hotel's permissions", async () => {
    const { w, deps } = world();
    expect(await recheckEnteredOperator(deps(ok))).toBe("permissions");
    expect(w.revoked).toBe(0); expect(w.gone).toBe(0); expect(w.perms).toEqual(["P-" + A]);
  });
  it("OE21 a deactivated operator is signed out; a hotel that is gone ends the entry only", async () => {
    let r = world();
    expect(await recheckEnteredOperator(r.deps(async (fn) => ({ data: fn === "fn_platform_operator_id" ? null : "x", error: null })))).toBe("revoked");
    expect(r.w.revoked).toBe(1);
    r = world();
    expect(await recheckEnteredOperator(r.deps(async (fn) => ({ data: fn === "fn_my_profile" ? null : "x", error: null })))).toBe("hotel_gone");
    expect(r.w.revoked).toBe(0); expect(r.w.gone).toBe(1);
  });
  it("OE22 a late hotel-A 'profile gone' answer after a switch to B does not end entry B (delayed RPC)", async () => {
    const { w, deps } = world(); const gate = defer<{ data: unknown; error: null }>();
    const p = recheckEnteredOperator(deps((fn) => (fn === "fn_my_profile" ? gate.promise : Promise.resolve({ data: "x", error: null }))));
    await Promise.resolve(); await Promise.resolve();
    w.org = B; w.token = 2;                     // the operator switched to hotel B while A's profile call was in flight
    gate.resolve({ data: null, error: null });  // A's answer: gone
    expect(await p).toBe("stale"); expect(w.gone).toBe(0); expect(w.org).toBe(B);
  });
  it("OE23 late permissions for hotel A never overwrite after a switch, a newer profile load, or sign-out", async () => {
    for (const change of [(w: ReturnType<typeof world>["w"]) => { w.org = B; w.token = 2; }, (w: ReturnType<typeof world>["w"]) => { w.token = 5; }, (w: ReturnType<typeof world>["w"]) => { w.signedIn = false; }]) {
      const { w, deps } = world(); const gate = defer<string>();
      const p = recheckEnteredOperator(deps(ok, () => gate.promise));
      for (let i = 0; i < 6; i++) await Promise.resolve();
      change(w); gate.resolve("P-old");
      expect(await p).toBe("stale"); expect(w.perms).toEqual([]);
    }
  });
  it("OE24 a late 'operator revoked' answer after sign-out or a switch does not sign anyone out again", async () => {
    const { w, deps } = world(); const gate = defer<{ data: unknown; error: null }>();
    const p = recheckEnteredOperator(deps((fn) => (fn === "fn_platform_operator_id" ? gate.promise : Promise.resolve({ data: "x", error: null }))));
    w.org = B; w.token = 2; gate.resolve({ data: null, error: null });
    expect(await p).toBe("stale"); expect(w.revoked).toBe(0);
  });
  it("OE25 an rpc error on either call changes nothing (no sign-out, no entry end, no permissions write, no throw)", async () => {
    for (const bad of ["fn_platform_operator_id", "fn_my_profile"]) {
      const { w, deps } = world();
      const res = await recheckEnteredOperator(deps(async (fn) => (fn === bad ? { data: null, error: { message: "network" } } : { data: "x", error: null })));
      expect(res).toBe("error"); expect(w.revoked).toBe(0); expect(w.gone).toBe(0); expect(w.perms).toEqual([]); expect(w.org).toBe(A);
    }
  });
  it("OE26 a late 'operator revoked' after sign-out (same org, token bumped by nothing) does not sign out twice", async () => {
    const { w, deps } = world(); const gate = defer<{ data: unknown; error: null }>();
    const p = recheckEnteredOperator(deps((fn) => (fn === "fn_platform_operator_id" ? gate.promise : Promise.resolve({ data: "x", error: null }))));
    w.signedIn = false; gate.resolve({ data: null, error: null });
    expect(await p).toBe("stale"); expect(w.revoked).toBe(0);
  });
  it("OE27 a loadPermissions failure still rejects (the caller's catch handles it, unlike an rpc error)", async () => {
    const { deps } = world();
    await expect(recheckEnteredOperator(deps(ok, async () => { throw new Error("x"); }))).rejects.toThrow();
  });
});
