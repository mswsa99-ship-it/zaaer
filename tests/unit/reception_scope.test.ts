import { describe, it, expect } from "vitest";
import { receptionHotelScope, receptionKeys } from "../../src/lib/receptionScope";
const A = "00000000-0000-0000-0000-00000000000a", B = "00000000-0000-0000-0000-00000000000b";
describe("reception conversation scope (0167): hotel + branch, never branch alone", () => {
  it("OE13 branchless A then B (operator) never share a key; same hotel with a branch differs from branchless", () => {
    const a = receptionKeys(receptionHotelScope({ operatorHotel: A, staffOrganization: null, guestScope: "g" }), null);
    const b = receptionKeys(receptionHotelScope({ operatorHotel: B, staffOrganization: null, guestScope: "g" }), null);
    expect(a.conv).not.toBe(b.conv); expect(a.at).not.toBe(b.at);
    expect(receptionKeys(A, "br1").conv).not.toBe(a.conv);
    expect(a.conv).toBe(receptionKeys(A, null).conv);   // stable for the same context
  });
  it("OE14 ordinary staff use their own hotel; the entered hotel wins over a stale staff organization; a guest link uses its own scope", () => {
    expect(receptionHotelScope({ operatorHotel: null, staffOrganization: A, guestScope: "g" })).toBe(A);
    expect(receptionHotelScope({ operatorHotel: B, staffOrganization: A, guestScope: "g" })).toBe(B);
    expect(receptionHotelScope({ operatorHotel: null, staffOrganization: null, guestScope: "slug1" })).toBe("guest:slug1");
    expect(receptionKeys("guest:slug1", null).conv).not.toBe(receptionKeys("guest:slug2", null).conv);
    expect(receptionKeys(A, null).conv).not.toMatch(/^reception_conversation_id:none$/);   // no unscoped fallback
  });
});
