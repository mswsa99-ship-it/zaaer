import type { ReservationDetail } from "./api";

/** A new invoice starts with the whole stay — after the last partial invoice, when there is one; everything left once the
 *  partial invoices reach the departure. */
export function invoiceDefaults(d: ReservationDetail): { mode: "period" | "remaining"; from: string; to: string } {
  const r = d.reservation;
  const last = (d.invoices ?? []).filter((i) => i.status === "issued" && i.doc_kind !== "credit_note" && !i.credited && i.scope === "period").map((i) => i.period_to).sort().pop() ?? null;
  if (last && last >= r.check_out) return { mode: "remaining", from: r.check_in, to: r.check_out };
  return { mode: "period", from: last && last > r.check_in ? last : r.check_in, to: r.check_out };
}

