import { describe, it, expect } from "vitest";
import { saveCompanyTaxAfterCreate } from "../../src/lib/companyTaxSave";
import { checkPoBox } from "../../src/lib/buyerTax";

const mk = (failOn: string[] = []) => {
  const calls: Array<{ id: string; vat: string | null; po: string | null; address: unknown; version: number | undefined }> = [];
  return { calls, api: {
    detail: async (id: string) => ({ reservation: { version: id === "b" ? 7 : 3, company_address: id === "a" ? { city: "x" } : null } }),
    setCompanyTax: async (id: string, vat: string | null, address: Record<string, string> | null, po: string | null, version?: number) => { if (failOn.includes(id)) throw new Error("boom"); calls.push({ id, vat, po, address, version }); return { ok: true }; },
  } };
};

describe("saveCompanyTaxAfterCreate", () => {
  it("saves on every reservation of a group with its own version and keeps an existing address", async () => {
    const m = mk(); const out = await saveCompanyTaxAfterCreate(["a", "b", "c"], "300000000000003", "55", m.api);
    expect(out.saved).toEqual(["a", "b", "c"]); expect(out.failed).toEqual([]);
    expect(m.calls.map((c) => [c.id, c.version, c.po])).toEqual([["a", 3, "55"], ["b", 7, "55"], ["c", 3, "55"]]);
    expect(m.calls[0].address).toEqual({ city: "x" });
  });
  it("a failure never throws and never stops the others: it is reported per reservation", async () => {
    const m = mk(["b"]); const out = await saveCompanyTaxAfterCreate(["a", "b", "c"], "", "55", m.api);
    expect(out.saved).toEqual(["a", "c"]); expect(out.failed.map((f) => f.id)).toEqual(["b"]);
  });
  it("does nothing when neither value was typed", async () => {
    const m = mk(); expect(await saveCompanyTaxAfterCreate(["a"], "", "", m.api)).toEqual({ saved: [], failed: [] }); expect(m.calls).toEqual([]);
  });
});

describe("checkPoBox (hygiene only, no format rule)", () => {
  it("trims, accepts any ordinary text of any length, and refuses control characters", () => {
    expect(checkPoBox("  ص.ب 4321 ")).toBe("ص.ب 4321"); expect(checkPoBox("")).toBe(""); expect(checkPoBox("x".repeat(100))).toHaveLength(100);
    expect(() => checkPoBox("1\n2")).toThrow(/po_box/);
  });
});
