import { describe, it, expect } from "vitest";
import { signalSourceTable } from "../../src/demo/client";
import { deleteSignalScope } from "../../src/lib/operatorEntry";

describe("demo realtime signal listeners", () => {
  it("a plain table listener keeps its table", () => {
    expect(signalSourceTable({ table: "rooms" })).toBe("rooms");
  });
  it("the units board and key-box alert signal (source rooms) maps to the rooms table", () => {
    expect(signalSourceTable({ table: "realtime_deletes", ...deleteSignalScope("rooms") })).toBe("rooms");
  });
  it("every staff-scoped source maps to its own table", () => {
    for (const t of ["reservations", "conversations", "tickets", "housekeeping_tasks", "vouchers", "branches"])
      expect(signalSourceTable({ table: "realtime_deletes", ...deleteSignalScope(t) })).toBe(t);
  });
  it("an operator-scoped filter or one with extra clauses never fires and never leaks clauses into a table name", () => {
    expect(signalSourceTable({ table: "realtime_deletes", filter: "organization_id=eq.x" })).toBe("realtime_deletes");
    expect(signalSourceTable({ table: "realtime_deletes", filter: "source=eq.rooms,organization_id=eq.x" })).toBe("realtime_deletes");
    expect(signalSourceTable({ table: "realtime_deletes", filter: "source=eq.rooms&x=1" })).toBe("realtime_deletes");
  });
});
