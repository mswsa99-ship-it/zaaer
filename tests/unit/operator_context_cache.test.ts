import { describe, it, expect, vi, beforeEach } from "vitest";
let nextName = "Hotel A";
vi.mock("../../src/lib/supabase", () => ({ supabase: { rpc: vi.fn(async () => ({ data: { name_ar: nextName, name_en: null, logo: null }, error: null })) } }));
import { enterOperatorHotel, leaveOperatorHotel, onOperatorContextChange, takeEntryNotice, operatorHotel } from "../../src/lib/operatorEntry";
import { loadOrganization, organizationName } from "../../src/lib/organization";

const A = "00000000-0000-0000-0000-00000000000a", B = "00000000-0000-0000-0000-00000000000b";
const ok = async () => ({ data: { ok: true }, error: null });
beforeEach(() => { leaveOperatorHotel(); try { localStorage.clear(); } catch { /* none */ } });

describe("operator context vs hotel-scoped client state (0167)", () => {
  it("OE09 enter A, leave, enter B: hotel A's name is never shown inside hotel B (module and localStorage cache)", async () => {
    nextName = "Hotel A";
    await enterOperatorHotel(A, "u1", ok, "A"); await loadOrganization(true);
    expect(organizationName()).toBe("Hotel A");
    leaveOperatorHotel();
    await enterOperatorHotel(B, "u1", ok, "B");
    expect(organizationName()).not.toBe("Hotel A");   // B starts with nothing cached, not A's name
    nextName = "Hotel B"; await loadOrganization(true);
    expect(organizationName()).toBe("Hotel B");
    leaveOperatorHotel(); await enterOperatorHotel(A, "u1", ok, "A");
    expect(organizationName()).toBe("Hotel A");   // and A's own cache is A's
  });
  it("OE10 every context change (enter, switch, leave) notifies cache owners; a no-op leave does not", async () => {
    const fn = vi.fn(); const off = onOperatorContextChange(fn);
    leaveOperatorHotel(); expect(fn).toHaveBeenCalledTimes(0);
    await enterOperatorHotel(A, "u1", ok); expect(fn).toHaveBeenCalledTimes(1);
    await enterOperatorHotel(B, "u1", ok); expect(fn.mock.calls.length).toBeGreaterThanOrEqual(2);
    const n = fn.mock.calls.length; leaveOperatorHotel(); expect(fn.mock.calls.length).toBe(n + 1);
    off();
  });
  it("OE12 a switch notifies once on its final outcome (not at the clear); a failure leaves a one-time notice; a failure with no prior entry notifies nobody", async () => {
    const refused = async () => ({ data: null, error: { message: "FORBIDDEN" } });
    await enterOperatorHotel(A, "u1", ok);
    const fn = vi.fn(); const off = onOperatorContextChange(fn);
    let during = -1;
    await enterOperatorHotel(B, "u1", async () => { during = fn.mock.calls.length; return { data: { ok: true }, error: null }; });
    expect(during).toBe(0);                 // nothing fired at the silent clear, while the call was in flight
    expect(fn).toHaveBeenCalledTimes(1);    // one notice on success
    fn.mockClear();
    expect((await enterOperatorHotel(A, "u1", refused)).ok).toBe(false);
    expect(fn).toHaveBeenCalledTimes(1);    // the failed switch ended an existing entry: one notice
    expect(operatorHotel()).toBeNull();
    expect(takeEntryNotice()).toBe("enter_failed"); expect(takeEntryNotice()).toBeNull();
    fn.mockClear();
    await enterOperatorHotel(A, "u1", refused);   // no entry existed
    expect(fn).toHaveBeenCalledTimes(0);
    off(); takeEntryNotice();
    await enterOperatorHotel(A, "u1", refused); expect(takeEntryNotice(Date.now() + 31_000)).toBeNull();   // a stale notice is not shown by a much later mount
    await enterOperatorHotel(A, "u1", refused); await enterOperatorHotel(A, "u1", ok); expect(takeEntryNotice()).toBeNull();   // a later successful entry drops it
    leaveOperatorHotel();
  });
});
