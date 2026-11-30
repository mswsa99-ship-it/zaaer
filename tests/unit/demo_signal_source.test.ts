import { describe, it, expect } from "vitest";
import { signalSourceTable } from "../../src/demo/client";
import { deleteSignalScope } from "../../src/lib/operatorEntry";

describe("demo realtime signal listeners", () => {
  it("a plain table listener keeps its table", () => {
    expect(signalSourceTable({ table: "rooms" })).toBe("rooms");
  });
  it("a staff signal listener maps to its source table", () => {
    expect(signalSourceTable({ table: "realtime_deletes", ...deleteSignalScope("rooms") })).toBe("rooms");
  });
  it("an operator-scoped signal (organization filter) fires on any change", () => {
    expect(signalSourceTable({ table: "realtime_deletes", filter: "organization_id=eq.x" })).toBe("*");
  });
  it("a filter with extra clauses does not leak them into the table name", () => {
    expect(signalSourceTable({ table: "realtime_deletes", filter: "source=eq.rooms,organization_id=eq.x" })).toBe("*");
    expect(signalSourceTable({ table: "realtime_deletes", filter: "source=eq.rooms&x=1" })).toBe("*");
  });
});
