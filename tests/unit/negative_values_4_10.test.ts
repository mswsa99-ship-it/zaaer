import { describe, expect, it } from "vitest";
import { hasNegativeSign, numericText } from "../../src/lib/validation";
import { sanitizeMoneyText } from "../../src/lib/money";
import { percentToBp } from "../../src/lib/money";
import { parseFinanceThreshold } from "../../src/lib/financeControls";
import { readFileSync } from "node:fs";

// Plan 4.10: a negative amount or quantity is told to the person at once and refused by the server.
describe("4.10 negative values in number fields", () => {
  it("sees a minus in every spelling a keyboard can produce", () => {
    for (const s of ["-5", "5-", "−5", "–5", "－5", "﹣5", "-٥"]) expect(hasNegativeSign(s)).toBe(true);
  });
  it("sees no minus in ordinary numbers", () => {
    for (const s of ["", "5", "12.50", "٥٠", "0"]) expect(hasNegativeSign(s)).toBe(false);
  });
  it("the field helper never keeps a minus in a value it hands up", () => {
    expect(numericText("-5")).toBe("5");
    expect(numericText("-5.5", { decimals: true })).toBe("5.5");
  });
  it("the server's negative_value code has Arabic text, not the generic fallback", () => {
    const src = readFileSync("src/lib/api.ts", "utf8");
    expect(src).toMatch(/negative_value: "[^"]*السالبة/);
  });
  it("decimals, Arabic digits, pasted and cleared text are kept by the number field", () => {
    expect(numericText("12.50", { decimals: true })).toBe("12.50");
    expect(numericText("٧٫٥", { decimals: true })).toBe("7.5");
    expect(numericText("٥٠")).toBe("50");
    expect(numericText("")).toBe("");
    expect(numericText("1,200")).toBe("1200");
  });
  it("a field that may be negative (counted opening, day-closing difference, ledger) still takes a minus; a plain money field does not", () => {
    expect(sanitizeMoneyText("-150", true)).not.toBeNull();
    expect(sanitizeMoneyText("-150", false)).toBeNull();
    expect(sanitizeMoneyText("150", false)).toBe("150");
  });
  it("text fields that read their own text at save (commission %, finance thresholds) refuse a negative, so nothing is written", () => {
    expect(percentToBp("-5")).toBeNull();
    expect(percentToBp("0")).toBe(0);
    expect(percentToBp("12.5")).toBe(1250);
    expect(() => parseFinanceThreshold("-5")).toThrow();
    expect(parseFinanceThreshold("0")).toBe(0);
  });
});
