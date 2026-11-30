import type { Invoice } from "./api";

/** 0166: the relation between a credit note, the invoice it cancels and the replacement, read from the stored links (no certification claim). */
export function invoiceLinks(inv: Invoice, all: readonly Invoice[]): string {
  const num = (id?: string | null) => all.find((x) => x.id === id)?.number;
  const parts: string[] = [];
  if (inv.credit_note_of) parts.push(`إشعار دائن للفاتورة ${num(inv.credit_note_of) ?? "(غير ظاهرة في هذه القائمة)"}`);
  if (inv.replaces_invoice_id) parts.push(`بديلة عن الفاتورة ${num(inv.replaces_invoice_id) ?? "(غير ظاهرة في هذه القائمة)"}`);
  const cn = all.find((x) => x.credit_note_of === inv.id); if (cn) parts.push(`أُلغيت بالإشعار الدائن ${cn.number}`);
  const rep = all.find((x) => x.replaces_invoice_id === inv.id); if (rep) parts.push(`وحلّت محلها الفاتورة ${rep.number}`);
  return parts.join(" · ");
}
