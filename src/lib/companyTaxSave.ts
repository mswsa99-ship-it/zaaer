/**
 * After a (possibly multi-unit) booking is created, save the company VAT number and P.O. box on EVERY reservation the booking
 * made (a multi-unit booking is one reservation per unit sharing a group_ref). Each reservation is saved on its own with its
 * own version, an existing national address is kept, and a failure never throws: the booking already exists, so the caller
 * reports what failed instead of creating again.
 */
export interface CompanyTaxApi {
  detail: (id: string) => Promise<{ reservation: { version: number; company_address?: unknown } } | null>;
  setCompanyTax: (id: string, vat: string | null, address: Record<string, string> | null, poBox: string | null, version?: number) => Promise<unknown>;
}
export async function saveCompanyTaxAfterCreate(ids: string[], vat: string, poBox: string, api: CompanyTaxApi): Promise<{ saved: string[]; failed: Array<{ id: string; error: unknown }> }> {
  const saved: string[] = []; const failed: Array<{ id: string; error: unknown }> = [];
  if (!vat && !poBox) return { saved, failed };
  for (const id of ids) {
    try {
      const det = await api.detail(id); if (!det) throw new Error("RESERVATION_NOT_FOUND");
      await api.setCompanyTax(id, vat || null, (det.reservation.company_address ?? null) as Record<string, string> | null, poBox || null, det.reservation.version);
      saved.push(id);
    } catch (error) { failed.push({ id, error }); }
  }
  return { saved, failed };
}
