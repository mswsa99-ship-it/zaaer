import { describe, expect, it } from "vitest";
import { canOfferInvoiceCorrection } from "../../src/lib/individualPermissions";
import type { IndividualPermissions } from "../../src/lib/individualPermissions";

const ind = (pages: IndividualPermissions["pages"]): IndividualPermissions => ({ mode: "individual", revision: 1, pages, sensitive: [], homePage: null });
const legacy: IndividualPermissions = { mode: "legacy", revision: 0, pages: {}, sensitive: [], homePage: null };

// Mirrors the 0166 SQL gate: owner; individual = page /staff/payments delete; legacy = owner/manager; nothing else.
describe("invoice correction visibility matches the database gate", () => {
  it("IC01 owner always", () => { expect(canOfferInvoiceCorrection("owner", legacy)).toBe(true); expect(canOfferInvoiceCorrection("owner", ind({}))).toBe(true); });
  it("IC02 legacy: manager yes; supervisor and finance no even with the old invoice.edit capability", () => {
    expect(canOfferInvoiceCorrection("manager", legacy)).toBe(true);
    expect(canOfferInvoiceCorrection("supervisor", legacy)).toBe(false);
    expect(canOfferInvoiceCorrection("finance", legacy)).toBe(false);
  });
  it("IC03 individual: page delete decides, role does not", () => {
    expect(canOfferInvoiceCorrection("supervisor", ind({ "/staff/payments": { view: true, delete: true } }))).toBe(true);
    expect(canOfferInvoiceCorrection("manager", ind({ "/staff/payments": { view: true, edit: true } }))).toBe(false);
    expect(canOfferInvoiceCorrection("manager", ind({ "/staff/payments": { delete: true } }))).toBe(false);
    expect(canOfferInvoiceCorrection("manager", ind({}))).toBe(false);
  });
  it("IC04 no grants or no role: nothing", () => { expect(canOfferInvoiceCorrection(undefined, null)).toBe(false); expect(canOfferInvoiceCorrection("manager", undefined)).toBe(false); });
});

import { invoiceLinks } from "../../src/lib/invoiceLinks";
import { buildInvoicePrint } from "../../src/lib/printDocs";
describe("document relation text and print", () => {
  const base: any = { status: "issued", version: 1, issued_at: "2026-11-29T10:00:00Z", issued_by: "x", period_from: "2026-11-01", period_to: "2026-11-05", bill_to: {}, lines: [], subtotal_halalas: 0, tax_halalas: 0, total_halalas: 0 };
  const orig = { ...base, id: "a", number: "INV-1", doc_kind: "invoice", credited: true };
  const cn = { ...base, id: "b", number: "INV-2", doc_kind: "credit_note", credit_note_of: "a" };
  const rep = { ...base, id: "c", number: "INV-3", doc_kind: "invoice", replaces_invoice_id: "a" };
  const all = [orig, cn, rep];
  it("IC05 each document names its relatives by number", () => {
    expect(invoiceLinks(orig, all)).toContain("INV-2"); expect(invoiceLinks(orig, all)).toContain("INV-3");
    expect(invoiceLinks(cn, all)).toBe("إشعار دائن للفاتورة INV-1");
    expect(invoiceLinks(rep, all)).toBe("بديلة عن الفاتورة INV-1");
    expect(invoiceLinks({ ...base, id: "z", number: "INV-9" }, all)).toBe("");
  });
  it("IC06 a partial list never shows an empty relation", () => {
    expect(invoiceLinks(cn, [cn])).toContain("غير ظاهرة"); expect(invoiceLinks(cn, [cn])).not.toMatch(/الفاتورة\s*$/);
  });
  it("IC07 the printout carries the relation line and the credit-note title", () => {
    const html = buildInvoicePrint({ ...cn, docKind: "credit_note", kindLabel: "إشعار دائن", relation: invoiceLinks(cn, all) } as any, { } as any, "a4");
    expect(html).toContain("<h1>إشعار دائن</h1>"); expect(html).toContain("إشعار دائن للفاتورة INV-1"); expect(html).toContain("المرجع"); expect(html).toContain("رقم الإشعار الدائن"); expect(html).not.toContain("رقم الفاتورة"); expect(html).toContain("يُلغي أثر الفاتورة المرجعية");
    const rep2 = buildInvoicePrint({ ...rep, docKind: "invoice", kindLabel: "فاتورة: بديلة", relation: invoiceLinks(rep, all) } as any, {} as any, "a4");
    expect(rep2).toContain("رقم الفاتورة"); expect(rep2).toContain("بديلة عن الفاتورة INV-1"); expect(rep2).not.toContain("رقم الإشعار الدائن");
  });
});

it("IC08 the credit-note labels follow the stored kind, not the label text", () => {
  const b: any = { status: "issued", version: 1, issued_at: "2026-11-30T01:00:00Z", issued_by: null, period_from: "2026-11-01", period_to: "2026-11-05", bill_to: {}, lines: [], subtotal_halalas: 0, tax_halalas: 0, total_halalas: 0, number: "INV-5" };
  const asCredit = buildInvoicePrint({ ...b, docKind: "credit_note", kindLabel: "any text" } as any, {} as any, "a4");
  const asInvoice = buildInvoicePrint({ ...b, docKind: "invoice", kindLabel: "إشعار دائن" } as any, {} as any, "a4");
  expect(asCredit).toContain("رقم الإشعار الدائن"); expect(asCredit).toContain("يُلغي أثر الفاتورة المرجعية");
  expect(asInvoice).toContain("رقم الفاتورة"); expect(asInvoice).not.toContain("يُلغي أثر الفاتورة المرجعية");
});

import { invoiceDefaults } from "../../src/lib/invoiceDefaults";
describe("new-invoice defaults count only live invoices", () => {
  const inv = (o: any) => ({ status: "issued", scope: "period", doc_kind: "invoice", credited: false, ...o });
  const detail = (invoices: any[]): any => ({ reservation: { check_in: "2026-12-01", check_out: "2026-12-10" }, invoices });
  it("IC09 a live partial invoice moves the start; a credited one or a credit note does not", () => {
    expect(invoiceDefaults(detail([inv({ period_to: "2026-12-05" })]))).toEqual({ mode: "period", from: "2026-12-05", to: "2026-12-10" });
    expect(invoiceDefaults(detail([inv({ period_to: "2026-12-05", credited: true })]))).toEqual({ mode: "period", from: "2026-12-01", to: "2026-12-10" });
    expect(invoiceDefaults(detail([inv({ period_to: "2026-12-05", doc_kind: "credit_note" })]))).toEqual({ mode: "period", from: "2026-12-01", to: "2026-12-10" });
  });
  it("IC10 a credited invoice covering the whole stay does not switch to 'remaining'; its live replacement does", () => {
    const credited = inv({ period_to: "2026-12-10", credited: true }), cn = inv({ period_to: "2026-12-10", doc_kind: "credit_note" });
    expect(invoiceDefaults(detail([credited, cn])).mode).toBe("period");
    expect(invoiceDefaults(detail([credited, cn, inv({ period_to: "2026-12-10" })])).mode).toBe("remaining");
  });
});
