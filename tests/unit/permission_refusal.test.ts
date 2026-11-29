import { describe, it, expect } from "vitest";
import { isPermissionRefusal } from "../../src/lib/permissionRefusal";

describe("isPermissionRefusal — only an actual permission refusal may hide an optional read", () => {
  it("recognises permission refusals: matrix FORBIDDEN, SQLSTATE 42501, RLS", () => {
    expect(isPermissionRefusal(new Error("FORBIDDEN: rates"))).toBe(true);
    expect(isPermissionRefusal(new Error("FORBIDDEN: rates (limited)"))).toBe(true);
    expect(isPermissionRefusal(Object.assign(new Error("permission denied for function fn_rate_calendar"), { code: "42501" }))).toBe(true);
    expect(isPermissionRefusal(new Error("new row violates row-level security policy"))).toBe(true);
  });

  it("does not swallow faults: network, server error, a function the server lacks, validation", () => {
    expect(isPermissionRefusal(new Error("Failed to fetch"))).toBe(false);
    expect(isPermissionRefusal(new Error("500 Internal Server Error"))).toBe(false);
    // PostgREST PGRST202: a server without fn_rate_calendar — must surface to grant-holders, not hide
    expect(isPermissionRefusal(new Error("Could not find the function public.fn_rate_calendar(p_branch, p_from, p_to) in the schema cache"))).toBe(false);
    expect(isPermissionRefusal(new Error("VALIDATION: range"))).toBe(false);
    expect(isPermissionRefusal(new Error("duplicate key value violates unique constraint"))).toBe(false);
  });
});
