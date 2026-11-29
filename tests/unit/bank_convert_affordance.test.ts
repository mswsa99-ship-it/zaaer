// The convert button follows the approved contract (edit, not add alone); server (0160) stays the authority.
import { describe, it, expect } from "vitest";
import { canOfferBankWrite } from "../../src/lib/bankAffordances";
import type { IndividualPermissions } from "../../src/lib/individualPermissions";

const P = "/admin/bank-mail";
const ind = (pages: IndividualPermissions["pages"], sensitive: string[]): IndividualPermissions => ({ mode: "individual", revision: 1, pages, sensitive, homePage: null });
describe("bank write affordance (assign, match, unmatch, reparse, convert: one exact-action rule)", () => {
  it("legacy account with the capability: offered, as before", () => { expect(canOfferBankWrite(true, undefined)).toBe(true); expect(canOfferBankWrite(true, { mode: "legacy", revision: 0, pages: {}, sensitive: [], homePage: null })).toBe(true); });
  it("legacy account without the capability: not offered", () => { expect(canOfferBankWrite(false, undefined)).toBe(false); });
  it("individual add-only with the sensitive grant: NOT offered", () => { expect(canOfferBankWrite(true, ind({ [P]: { view: true, add: true } }, ["bank.manage"]))).toBe(false); });
  it("individual edit with the sensitive grant: offered", () => { expect(canOfferBankWrite(true, ind({ [P]: { view: true, edit: true } }, ["bank.manage"]))).toBe(true); });
  it("individual edit without the sensitive grant: NOT offered", () => { expect(canOfferBankWrite(true, ind({ [P]: { view: true, edit: true } }, []))).toBe(false); });
  it("individual view only: NOT offered", () => { expect(canOfferBankWrite(true, ind({ [P]: { view: true } }, ["bank.manage"]))).toBe(false); });
  it("edit granted on another page only: NOT offered", () => { expect(canOfferBankWrite(true, ind({ "/staff/bank": { view: true, edit: true } }, ["bank.manage"]))).toBe(false); });
  it("individual account the capability list does not carry: NOT offered", () => { expect(canOfferBankWrite(false, ind({ [P]: { view: true, edit: true } }, ["bank.manage"]))).toBe(false); });
});
