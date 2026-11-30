import { deleteSignalScope } from "../lib/operatorEntry";
/**
 * Stay management + financial ledger for one reservation (Zaaer core):
 * charges · receipts/deposits · refunds · invoices · extend/shorten · switch room · cancel / no-show · allocation history.
 * Every button explains its effect before executing; nothing here writes to tables directly.
 */
import { Notice } from "./roomai";
import type { ReactNode } from "react";
import { useCallback, useEffect, useState } from "react";
import { auditActionLabel } from "../lib/auditLabels";
import { Wallet, Receipt, Undo2, FileText, CalendarRange, ArrowLeftRight, Ban, UserX, History, Plus, ShieldAlert, Hammer, PencilLine } from "lucide-react";
import { opsApi, ratesApi, stayApi, invoiceApi, toArabicError, newIdempotencyKey, type ReservationDetail, type Finance, type StayNight, type DiscountAllowance, type GroupSummary } from "../lib/api";
import { InvoiceDialog, InvoiceList } from "./Invoices";
import { CancelDialog } from "./Guests";
import { useAuth } from "../lib/auth";
import { canOfferInvoiceCorrection } from "../lib/individualPermissions";
import { supabase } from "../lib/supabase";
import { Card, Badge, ErrorBanner, Spinner, AmountBox, AmountGrid } from "./ui";
import { checkVatNumber, checkBuyerAddress, checkPoBox, BUYER_ADDRESS_LABELS_AR } from "../lib/buyerTax";
import { latinDigits } from "../lib/validation";
import { Modal, Field, ActionForm, Submit, MoneyInput, ReasonInput , NumberInput} from "./forms";
import { PAYMENT_METHOD_LABELS, VOUCHER_KIND_LABELS, CHARGE_KIND_LABELS, CLEANLINESS_LABELS, ACTIVE_PAYMENT_METHODS, METHOD_ACCOUNT_KIND, METHOD_NEEDS_REFERENCE, type PaymentMethod, type VoucherKind, type ChargeKind } from "../lib/types";
import { useCashAccounts, accountLabel } from "../lib/useCashAccounts";
import type { CashAccount } from "../lib/api";
import { formatCurrency, formatDateTime, todayISO, COUNT, radioGroupKeys } from "../lib/utils";
import { PrintButton, stayPrintContext } from "./PrintButton";
import { buildVoucherPrint } from "../lib/printDocs";
import { useBranches } from "../lib/branch";
import { resyncOnSubscribed } from "../lib/realtimeResync";

const sar = (h: number | undefined | null) => formatCurrency((h ?? 0) / 100);
type Dialog = null | "receipt" | "deposit" | "refund" | "deposit_refund" | "deposit_apply" | "adjust" | "service" | "extend" | "switch" | "cancel" | "no_show" | "invoice" | "damage" | "company_tax";
type Voucher = NonNullable<ReservationDetail["vouchers"]>[number];
const DAY_MS = 24 * 3_600_000;

export function ReservationOperations({ reservationId, refreshKey, onChanged }: { reservationId: string; refreshKey?: unknown; onChanged: () => void }) {
  const { profile, can, canFull, permissions } = useAuth();
  // the permissions matrix decides (decision 71); with the approved matrix these are the roles of §16
  const canMoney = permissions.seesMoney;
  const canRefund = can("voucher.refund");
  const isMgr = canFull("voucher.correct");

  const [d, setD] = useState<ReservationDetail | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [dialog, setDialog] = useState<Dialog>(null);
  const [tab, setTab] = useState<"ledger" | "stay" | "history">("ledger");
  const [correcting, setCorrecting] = useState<Voucher | null>(null);
  const [group, setGroup] = useState<GroupSummary | null>(null);

  const load = useCallback(async () => { try { setD(await opsApi.detail(reservationId)); setError(null); } catch (e) { setError(toArabicError(e)); } }, [reservationId]);
  const accounts = useCashAccounts(canMoney ? d?.reservation.branch_id : null);
  const { branches } = useBranches();
  // the deposit the branch asks for (50 SAR per unit — decisions 33, 69), suggested in the deposit receipt
  const [depositDefault, setDepositDefault] = useState(5000);
  const branchOfRes = d?.reservation.branch_id;
  useEffect(() => {
    if (!branchOfRes) return;
    let alive = true;
    supabase.from("branches").select("default_deposit_halalas").eq("id", branchOfRes).maybeSingle().then(({ data }) => { if (alive && data) setDepositDefault(Number((data as { default_deposit_halalas: number }).default_deposit_halalas) || 0); });
    return () => { alive = false; };
  }, [branchOfRes]);
  useEffect(() => { load(); }, [load, refreshKey]);
  const groupRef = d?.reservation.group_ref as string | null | undefined;
  useEffect(() => { if (!groupRef) { setGroup(null); return; } opsApi.groupSummary(reservationId).then(setGroup).catch(() => setGroup(null)); }, [reservationId, groupRef, refreshKey]);
  useEffect(() => {
    const ch = supabase.channel(`ops-${reservationId}`).on("postgres_changes", { event: "INSERT", schema: "public", table: "realtime_deletes", ...deleteSignalScope("financial_vouchers") }, () => load()).subscribe(resyncOnSubscribed(()=>load()));
    return () => { supabase.removeChannel(ch); };
  }, [reservationId, load]);

  if (!d) return error ? <ErrorBanner message={error} /> : <div className="py-6 text-center"><Spinner /></div>;
  // B7 (note 8): every voucher prints on A4 or an 80 mm receipt, its amount in figures and words
  const printCtx = stayPrintContext(d, branches.find((b) => b.id === d.reservation.branch_id)?.name_ar ?? "", profile?.full_name);
  const printVoucher = (v: Voucher) => (
    <PrintButton testId={`print-voucher-${v.number}`} reservationId={d.reservation.id} build={(f, identity) => buildVoucherPrint({ number: v.number, kind: v.kind, kindLabel: VOUCHER_KIND_LABELS[v.kind as VoucherKind] ?? v.kind, amount_halalas: v.amount_halalas,
      methodLabel: v.kind === "deposit_apply" ? "من رصيد التأمين" : PAYMENT_METHOD_LABELS[v.method as PaymentMethod] ?? v.method, reference: v.reference, note: v.note, occurred_at: v.occurred_at, status: v.status,
      created_by_name: v.created_by_name ?? null, original_number: v.original_number ?? null, cancel_reason: v.cancel_reason }, { ...printCtx, identity }, f)} />
  );
  const r = d.reservation; const f = d.finance ?? ({ rent: 0, addons: 0, discounts: 0, penalties: 0, adjustments: 0, tax: 0, total: 0, received: 0, refunded: 0, deposit_applied: 0, net_collected: 0, balance_due: 0, credit: 0, deposit_received: 0, deposit_refunded: 0, deposit_balance: 0, payment_status: "pending" } as Finance);
  const open = !["cancelled", "rejected", "closed", "no_show"].includes(r.status);
  const done = async () => { setDialog(null); await load(); onChanged(); };
  const uninvoiced = d.invoicing?.uninvoiced_halalas ?? 0;
  // «تصحيح سند» (decision 11, §16): the owner and a manager any voucher; the supervisor the vouchers they issued, within 24 hours.
  // A voucher in a platform payout is corrected by cancelling the payout first.
  const canCorrect = (v: Voucher) => v.status === "approved" && !v.payout_id && (isMgr || (can("voucher.correct") && !!profile && v.created_by === profile.id && Date.parse(v.created_at ?? v.occurred_at) > Date.now() - DAY_MS));

  return (
    <div className="space-y-4">
      <Card>
        <div className="mb-3 flex flex-wrap items-center justify-between gap-2">
          <h2 className="flex items-center gap-2 text-base font-semibold text-ink-800"><Wallet className="h-5 w-5 text-brand-600" /> الملخص المالي</h2>
          <div className="flex max-w-full flex-wrap gap-1 rounded-xl bg-ink-50 p-1 text-xs">
            {(["ledger", "stay", "history"] as const).map((t) => <button key={t} onClick={() => setTab(t)} className={`rounded-lg px-3 py-1.5 ${tab === t ? "bg-white font-medium text-ink-800 shadow-sm" : "text-ink-500"}`}>{t === "ledger" ? "الدفتر" : t === "stay" ? "الإقامة" : "السجل"}</button>)}
          </div>
        </div>
        {canMoney && f ? <FinanceGrid f={f} /> : <p className="text-xs text-ink-400">البيانات المالية متاحة لأدوار الاستقبال والمالية والإدارة فقط.</p>}
        {tab === "ledger" && canMoney && (
          <div className="mt-4 flex flex-wrap gap-2 border-t border-ink-50 pt-3">
            {open && can("voucher.receipt") && <button onClick={() => setDialog("receipt")} className="btn-accent text-xs"><Receipt className="h-3.5 w-3.5" /> سند قبض إقامة</button>}
            {open && can("voucher.receipt") && <button onClick={() => setDialog("deposit")} className="btn-outline text-xs"><Receipt className="h-3.5 w-3.5" /> قبض تأمين</button>}
            {canRefund && f.received - f.refunded > 0 && <button onClick={() => setDialog("refund")} className="btn-outline text-xs"><Undo2 className="h-3.5 w-3.5" /> استرداد إقامة</button>}
            {can("deposit.refund") && f.deposit_balance > 0 && r.status !== "checked_in" && <button onClick={() => setDialog("deposit_refund")} className="btn-outline text-xs"><Undo2 className="h-3.5 w-3.5" /> رد تأمين</button>}
            {can("deposit.apply") && f.deposit_balance > 0 && f.balance_due > 0 && <button onClick={() => setDialog("deposit_apply")} className="btn-outline text-xs"><ArrowLeftRight className="h-3.5 w-3.5" /> تغطية رسوم من التأمين</button>}
            {can("damage.charge") && ["checked_in", "checked_out", "closed"].includes(r.status) && <button onClick={() => setDialog("damage")} className="btn-outline text-xs"><Hammer className="h-3.5 w-3.5" /> رسم ضرر</button>}
            {can("charges.add") && open && <button onClick={() => setDialog("service")} className="btn-outline text-xs"><Plus className="h-3.5 w-3.5" /> إضافة خدمة</button>}
            {(can("charges.add") || can("disc.before") || can("price.adjust")) && open && <button onClick={() => setDialog("adjust")} className="btn-outline text-xs"><Plus className="h-3.5 w-3.5" /> خصم / تسوية / غرامة</button>}
            {uninvoiced > 0 && can("invoice.issue") && <button onClick={() => setDialog("invoice")} className="btn-outline text-xs"><FileText className="h-3.5 w-3.5" /> إنشاء فاتورة</button>}
          </div>
        )}
        {tab === "stay" && (can("stay.extend") || can("room.assign") || can("res.cancel")) && (
          <div className="mt-4 flex flex-wrap gap-2 border-t border-ink-50 pt-3">
            {isMgr && r.booking_type === "company" && open && <button onClick={() => setDialog("company_tax")} className="btn-outline text-xs" data-testid="company-tax-open"><FileText className="h-3.5 w-3.5" /> الرقم الضريبي وصندوق البريد</button>}
            {can("stay.extend") && ["confirmed", "checked_in", "pending_verification"].includes(r.status) && <button onClick={() => setDialog("extend")} className="btn-outline text-xs"><CalendarRange className="h-3.5 w-3.5" /> تغيير المغادرة / تمديد</button>}
            {can("room.assign") && ["confirmed", "checked_in", "pending_verification"].includes(r.status) && <button onClick={() => setDialog("switch")} className="btn-outline text-xs"><ArrowLeftRight className="h-3.5 w-3.5" /> تبديل الوحدة</button>}
            {can("res.cancel") && ["confirmed", "pending_verification", "draft"].includes(r.status) && <button onClick={() => setDialog("cancel")} className="btn-ghost text-xs text-danger-600"><Ban className="h-3.5 w-3.5" /> إلغاء الحجز</button>}
            {can("res.cancel") && ["confirmed", "pending_verification"].includes(r.status) && r.check_in <= todayISO() && <button onClick={() => setDialog("no_show")} className="btn-ghost text-xs text-danger-600"><UserX className="h-3.5 w-3.5" /> عدم حضور</button>}
          </div>
        )}
      </Card>

      {tab === "ledger" && (
        <div className="grid gap-4 lg:grid-cols-2">
          <Card>
            <h3 className="mb-2 text-sm font-semibold text-ink-700">الرسوم</h3>
            <Table rows={(d.charges ?? []).map((c) => { const inv = c.invoiced_halalas ?? (c.invoice_id ? c.total_halalas : 0);
              return [<span key="k" className="text-xs text-ink-400">{CHARGE_KIND_LABELS[c.kind as ChargeKind] ?? c.kind}</span>, c.description, <span key="v" dir="ltr" className={c.total_halalas < 0 ? "text-success-600" : ""}>{sar(c.total_halalas)}</span>,
                c.total_halalas !== 0 && inv === c.total_halalas ? <Badge key="i" className="bg-ink-100 text-ink-500">مفوتر</Badge> : inv !== 0 ? <Badge key="i" className="bg-brand-500/10 text-brand-700"><span title={`فُوتر ${sar(inv)}`}>مفوتر جزئيًا</span></Badge> : ""]; })} empty="لا رسوم" />
          </Card>
          <Card>
            <h3 className="mb-2 text-sm font-semibold text-ink-700">السندات</h3>
            <VoucherList rows={(d.vouchers ?? []).map((v) => [<span key="n" className="font-mono text-xs">{v.number}</span>, <span key="k">{VOUCHER_KIND_LABELS[v.kind as VoucherKind] ?? v.kind}<div className="mt-1 flex min-w-0 flex-wrap gap-x-2 gap-y-0.5 break-words text-[12px] text-rai-ink-muted"><span>{v.kind === "deposit_apply" ? "من رصيد التأمين" : PAYMENT_METHOD_LABELS[v.method as PaymentMethod] ?? v.method}</span>{accounts.nameOf(v.account_id) && <span>{accounts.nameOf(v.account_id)}</span>}{v.reference && <span>المرجع: <bdi dir="ltr" className="font-mono">{v.reference}</bdi></span>}<span><bdi dir="rtl">{formatDateTime(v.occurred_at)}</bdi></span>{v.created_by_name && <span>{v.created_by_name}</span>}</div>
                {v.original_number && <div className="text-[12px] text-brand-700">تصحيح للسند {v.original_number}</div>}
                {v.replaced_by_number && <div className="text-[12px] text-ink-500">صُحّح بالسند {v.replaced_by_number}</div>}</span>, <span key="v" dir="ltr" className={v.status === "cancelled" ? "line-through text-ink-400" : ""}>{sar(v.amount_halalas)}</span>,
              v.status === "cancelled" ? <div key="s" className="flex flex-col items-end gap-0.5"><Badge className="bg-danger-500/10 text-danger-600" >ملغى</Badge>{printVoucher(v)}</div> : (
                <div key="a" className="flex flex-col items-end gap-0.5">
                  {printVoucher(v)}
                  {canCorrect(v) && <button onClick={() => setCorrecting(v)} className="btn-ghost px-2 py-1 text-[12px]"><PencilLine className="h-3 w-3" /> تصحيح</button>}
                  {can("voucher.cancel") && !v.payout_id && <CancelVoucherButton id={v.id} onDone={done} />}
                  {v.payout_id && <span className="text-[12px] text-ink-400">ضمن مطابقة منصة</span>}
                </div>)])} empty="لا سندات" />
          </Card>
          {canMoney && ((d.invoices ?? []).length > 0 || uninvoiced !== 0) && (
            <Card className="lg:col-span-2">
              <InvoiceList d={d} canEdit={canOfferInvoiceCorrection(profile?.role, permissions.pageAccess)} canCancel={profile?.role === "owner" || profile?.role === "manager"} onDone={done} />
            </Card>
          )}
        </div>
      )}

      {tab === "stay" && (
        <Card>
          <h3 className="mb-2 text-sm font-semibold text-ink-700">سجل التخصيص (الوحدات والفترات)</h3>
          <Table rows={d.allocations.map((a) => [<span key="r" className="font-medium">{a.room_number}</span>, <span key="d" dir="ltr">{a.from_date} → {a.to_date}</span>, a.status === "active" ? <Badge key="s" className="bg-success-500/10 text-success-600">نشط</Badge> : a.status === "closed" ? <Badge key="s" className="bg-ink-100 text-ink-500">مغلق</Badge> : <Badge key="s" className="bg-danger-500/10 text-danger-600">ملغى</Badge>, <span key="x" className="text-xs text-ink-400">{a.reason ?? ""}</span>])} empty="لم تُخصص وحدة بعد" />
          <p className="mt-3 text-xs text-ink-400">متوسط سعر الليلة: {sar(r.nightly_rate_halalas)} · الوحدة الحالية: {d.room ? `${d.room.room_number} (${CLEANLINESS_LABELS[d.room.cleanliness]})` : "—"}</p>
          {canMoney && <StayNights reservationId={reservationId} version={r.version} />}
        </Card>
      )}

      {tab === "history" && (
        <Card>
          <h3 className="mb-2 flex items-center gap-2 text-sm font-semibold text-ink-700"><History className="h-4 w-4" /> سجل التعديلات</h3>
          <div className="space-y-2">
            {d.history.map((h, i) => (
              <div key={i} className="rounded-lg border border-ink-50 px-3 py-2 text-xs">
                <div className="flex justify-between"><span className="font-medium text-ink-700">{ACTION_LABELS[h.action] ?? auditActionLabel(h.action)}</span><span className="text-ink-400">{h.actor ?? "النظام"} · {formatDateTime(h.at)}</span></div>
                {h.details?.reason ? <p className="mt-0.5 text-ink-500">السبب: {String(h.details.reason)}</p> : null}
                {h.details?.before && h.details?.after ? <p className="mt-0.5 text-ink-400" dir="ltr">{JSON.stringify(h.details.before)} → {JSON.stringify(h.details.after)}</p> : null}
              </div>
            ))}
            {d.history.length === 0 && <p className="text-xs text-ink-400">لا أحداث.</p>}
          </div>
        </Card>
      )}

      {/* ---------- dialogs ---------- */}
      <VoucherDialog open={dialog === "receipt" || dialog === "deposit"} kind={dialog === "deposit" ? "deposit" : "receipt"} reservationId={reservationId} accounts={accounts.active} suggested={dialog === "deposit" ? depositDefault : f.balance_due} onClose={() => setDialog(null)} onDone={done} />
      <RefundDialog open={dialog === "refund" || dialog === "deposit_refund" || dialog === "deposit_apply"} kind={(dialog as "refund" | "deposit_refund" | "deposit_apply") ?? "refund"} reservationId={reservationId} accounts={accounts.active}
        payments={(d.vouchers ?? []).filter((v) => v.status === "approved" && v.kind === (dialog === "deposit_refund" ? "deposit" : "receipt"))} available={dialog === "refund" ? f.received - f.refunded : dialog === "deposit_apply" ? Math.min(f.deposit_balance, f.balance_due) : f.deposit_balance} onClose={() => setDialog(null)} onDone={done} />
      <DamageDialog open={dialog === "damage"} reservationId={reservationId} depositBalance={f.deposit_balance} onClose={() => setDialog(null)} onDone={done} />
      <AdjustDialog open={dialog === "adjust"} reservationId={reservationId} version={r.version} isMgr={can("price.adjust")} onClose={() => setDialog(null)} onDone={done} />
      <ServiceDialog open={dialog === "service"} reservationId={reservationId} branchId={r.branch_id} onClose={() => setDialog(null)} onDone={done} />
      <CompanyTaxDialog open={dialog === "company_tax"} d={d} onClose={() => setDialog(null)} onDone={done} />
      <ExtendDialog open={dialog === "extend"} d={d} onClose={() => setDialog(null)} onDone={done} />
      <SwitchDialog open={dialog === "switch"} d={d} onClose={() => setDialog(null)} onDone={done} />
      <CancelDialog open={dialog === "cancel"} d={d} group={group} onClose={() => setDialog(null)} onDone={done} />
      <ReasonDialog open={dialog === "no_show"} title="تسجيل عدم حضور" warning="عدم الحضور حالة مستقلة عن الإلغاء، يحرر الوحدة ولا يغير المال." onClose={() => setDialog(null)} onSubmit={async (reason) => { await opsApi.noShow(reservationId, reason); await done(); }} />
      <InvoiceDialog open={dialog === "invoice"} d={d} onClose={() => setDialog(null)} onDone={done} />
      <CorrectVoucherDialog v={correcting} accounts={accounts.active} onClose={() => setCorrecting(null)} onDone={async () => { setCorrecting(null); await done(); }} />
    </div>
  );
}

function FinanceGrid({ f }: { f: Finance }) {
  const cell = (l: string, v: number, cls = "text-ink-900") => <AmountBox key={l} label={l} value={sar(v)} tone={cls} />;
  return (
    <AmountGrid testId="finance-grid">
      {cell("الإجمالي", f.total)}{cell("المحصل", f.net_collected, "text-success-600")}{cell("المتبقي", f.balance_due, f.balance_due > 0 ? "text-warning-700" : "text-success-600")}{cell("رصيد للنزيل", f.credit, "text-brand-700")}
      {cell("تأمين مقبوض", f.deposit_received)}{cell("تأمين مسترد", f.deposit_refunded)}{cell("رصيد التأمين", f.deposit_balance, "text-brand-700")}{f.tax !== 0 && cell("الضريبة", f.tax, "text-ink-600")}
    </AmountGrid>
  );
}

function Table({ rows, empty }: { rows: Array<Array<React.ReactNode>>; empty: string }) {
  if (rows.length === 0) return <p className="text-xs text-ink-400">{empty}</p>;
  return <div className="divide-y divide-ink-50 text-sm">{rows.map((r, i) => <div key={i} className="grid grid-cols-[auto_1fr_auto_auto] items-center gap-3 py-2">{r.map((c, j) => <div key={j} className={j === 1 ? "min-w-0 text-ink-700" : ""}>{c}</div>)}</div>)}</div>;
}

function CancelVoucherButton({ id, onDone }: { id: string; onDone: () => Promise<void> }) {
  const [open, setOpen] = useState(false);
  return (<>
    <button onClick={() => setOpen(true)} className="btn-ghost px-2 py-1 text-[12px] text-danger-600">إلغاء السند</button>
    <ReasonDialog open={open} title="إلغاء سند" warning="الإلغاء يعكس أثر السند محاسبيًا ويبقي سجله. لا يعني أن مزود الدفع ردّ المبلغ للنزيل." onClose={() => setOpen(false)} onSubmit={async (reason) => { await opsApi.cancelVoucher(id, reason); setOpen(false); await onDone(); }} />
  </>);
}

/**
 * «تصحيح سند» (decision 11): the voucher is cancelled and its replacement issued in one step, with a reason, through the
 * same checks as any new voucher, and linked to it. No silent edit of an amount: both stay in the ledger.
 */
function CorrectVoucherDialog({ v, accounts, onClose, onDone }: { v: Voucher | null; accounts: CashAccount[]; onClose: () => void; onDone: () => Promise<void> }) {
  const [amount, setAmount] = useState<number | null>(null); const [method, setMethod] = useState<PaymentMethod>("cash"); const [accountId, setAccountId] = useState(""); const [ref, setRef] = useState(""); const [note, setNote] = useState(""); const [reason, setReason] = useState("");
  const [key, setKey] = useState(newIdempotencyKey());
  useEffect(() => {
    if (!v) return;
    setAmount(v.amount_halalas); setMethod((v.method as PaymentMethod) ?? "cash"); setAccountId(v.account_id ?? ""); setRef(v.reference ?? ""); setNote(v.note ?? ""); setReason(""); setKey(newIdempotencyKey());
  }, [v]);
  if (!v) return null;
  const moves = v.kind !== "deposit_apply";   // applying the deposit moves money between two balances: no method, no account
  const refund = v.kind === "refund" || v.kind === "deposit_refund";
  return (
    <Modal open title={`تصحيح السند ${v.number}`} onClose={onClose}>
      <ActionForm onSubmit={async () => {
        if (!amount || amount <= 0) throw new Error("VALIDATION: amount");
        if (!reason.trim()) throw new Error("VALIDATION: reason");
        if (moves && METHOD_NEEDS_REFERENCE.includes(method) && !ref.trim()) throw new Error("VALIDATION: reference_required");
        await invoiceApi.correctVoucher({ voucher_id: v.id, reason: reason.trim(), idempotency_key: key, amount_halalas: amount, note: note.trim() || null,
          ...(moves ? { method, reference: ref.trim() || null, account_id: METHOD_ACCOUNT_KIND[method] ? accountId || null : null } : {}) });
        await onDone();
      }}>
        <p className="mb-3 text-xs text-ink-500">يُلغى السند {v.number} بسبب «تصحيح» ويصدر بدله سند مرتبط به بالبيانات الصحيحة، ويمرّ بفحوص أي سند جديد. يبقى السندان في الدفتر، ويظهر التصحيح في قائمة المراجعة للمالك.</p>
        <div className="space-y-3">
          <Field label="المبلغ الصحيح"><MoneyInput valueHalalas={amount} onChange={setAmount} /></Field>
          {moves && <PaymentFields method={method} setMethod={setMethod} accountId={accountId} setAccountId={setAccountId} reference={ref} setReference={setRef} accounts={accounts} verb={refund ? "return" : "receive"} deposit={v.kind === "deposit" || v.kind === "deposit_refund"} />}
          <Field label="ملاحظة"><input className="input" value={note} onChange={(e) => setNote(e.target.value)} /></Field>
          <ReasonInput value={reason} onChange={setReason} label="سبب التصحيح (إلزامي)" />
        </div>
        <Submit label="تصحيح السند" onCancel={onClose} />
      </ActionForm>
    </Modal>
  );
}

function ReasonDialog({ open, title, warning, onClose, onSubmit }: { open: boolean; title: string; warning: string; onClose: () => void; onSubmit: (reason: string) => Promise<void> }) {
  const [reason, setReason] = useState("");
  return (
    <Modal open={open} title={title} onClose={onClose}>
      <ActionForm onSubmit={async () => { if (!reason.trim()) throw new Error("VALIDATION: reason"); await onSubmit(reason.trim()); setReason(""); }}>
        <div className="mb-3 flex items-start gap-2 rounded-xl bg-warning-500/10 p-3 text-xs text-warning-700"><ShieldAlert className="mt-0.5 h-4 w-4 shrink-0" />{warning}</div>
        <ReasonInput value={reason} onChange={setReason} />
        <Submit label="تأكيد" onCancel={onClose} danger />
      </ActionForm>
    </Modal>
  );
}

/**
 * The way money moves (decisions 13, 24, 25): one of four methods; cash in a cash box, the terminal and transfers in a
 * bank account (the default is chosen, any other active one can be), nothing for the platform; the terminal and the
 * transfer need their transaction number. The server applies the same rules.
 */
export function PaymentFields({ method, setMethod, accountId, setAccountId, reference, setReference, accounts, verb, deposit = false, atProperty = false }: {
  method: PaymentMethod; setMethod: (m: PaymentMethod) => void; accountId: string; setAccountId: (id: string) => void;
  reference: string; setReference: (r: string) => void; accounts: CashAccount[]; verb: "receive" | "return";
  /** The deposit is held and returned by the property itself; a platform never collects it. */
  deposit?: boolean;
  /** Paid at the property only (a product order, 0068): cash, card or transfer — a platform never collects it. */
  atProperty?: boolean;
}) {
  const methods = deposit || atProperty ? ACTIVE_PAYMENT_METHODS.filter((m) => m !== "ota_deferred") : ACTIVE_PAYMENT_METHODS;
  const kind = METHOD_ACCOUNT_KIND[method];
  const options = kind ? accounts.filter((a) => a.kind === kind) : [];
  const needsRef = METHOD_NEEDS_REFERENCE.includes(method);
  useEffect(() => {
    if (!kind) { if (accountId) setAccountId(""); return; }
    if (!options.some((a) => a.id === accountId)) setAccountId(options.find((a) => a.is_default)?.id ?? options[0]?.id ?? "");
  }, [kind, options, accountId, setAccountId]);
  return (
    <>
      <Field label={verb === "receive" ? "طريقة الدفع" : "طريقة الرد"}>
        <div className={`grid grid-cols-2 gap-2 ${methods.length === 4 ? "sm:grid-cols-4" : "sm:grid-cols-3"}`} role="radiogroup" onKeyDown={radioGroupKeys} aria-label={verb === "receive" ? "طريقة الدفع" : "طريقة الرد"}>
          {methods.map((m) => (
            <button key={m} type="button" role="radio" aria-checked={method === m} tabIndex={method === m ? 0 : -1} onClick={() => setMethod(m)}
              className={`rounded-xl border px-2 py-2 text-sm ${method === m ? "border-brand-500 bg-brand-50 font-medium text-brand-700" : "border-ink-100 text-ink-600 hover:border-ink-200"}`}>{PAYMENT_METHOD_LABELS[m]}</button>
          ))}
        </div>
      </Field>
      {kind && (
        <Field label={kind === "cash_box" ? "الصندوق" : "الحساب البنكي"}>
          {options.length === 0
            ? <p className="rounded-lg bg-warning-500/10 px-3 py-2 text-xs text-warning-700">لا يوجد {kind === "cash_box" ? "صندوق" : "حساب بنكي"} فعّال لهذا الفرع. يعرّفه المالك أو المدير من «الصناديق والحسابات».</p>
            : <select className="input" value={accountId} onChange={(e) => setAccountId(e.target.value)} aria-label={kind === "cash_box" ? "الصندوق" : "الحساب البنكي"}>{options.map((a) => <option key={a.id} value={a.id}>{accountLabel(a)}{a.is_default ? " (الافتراضي)" : ""}</option>)}</select>}
        </Field>
      )}
      {method === "ota_deferred"
        ? <Field label="مرجع المنصة (اختياري)" hint="المنصة تحصّل ثم تودع شهريًا؛ يُطابق الإيداع من «مطابقة المنصات»."><input className="input" dir="ltr" value={reference} onChange={(e) => setReference(e.target.value)} /></Field>
        : needsRef
          ? <Field label="رقم العملية (إلزامي)" hint={method === "pos" ? "كما في إيصال جهاز الشبكة." : "كما في إشعار التحويل."}><input className="input" dir="ltr" value={reference} onChange={(e) => setReference(e.target.value)} aria-label="رقم العملية" /></Field>
          : null}
    </>
  );
}

/** Vouchers as stacked cards: the number and amount on one line, the details wrapping under them, the actions in a row. A four-column table crushed the text to one or two letters per line on a phone. */
function VoucherList({ rows, empty }: { rows: ReactNode[][]; empty: string }) {
  if (rows.length === 0) return <p className="text-sm text-rai-ink-muted">{empty}</p>;
  return (
    <ul className="divide-y divide-rai-line" data-testid="voucher-list">
      {rows.map((r, i) => (
        <li key={i} className="py-3">
          <div className="flex items-baseline justify-between gap-3"><span className="min-w-0 break-all">{r[0]}</span><span className="shrink-0 text-sm font-semibold tabular-nums">{r[2]}</span></div>
          <div className="mt-1 min-w-0 break-words text-sm">{r[1]}</div>
          <div className="mt-2 flex flex-wrap items-center gap-2 [&>div]:flex-row [&>div]:flex-wrap [&>div]:items-center">{r[3]}</div>
        </li>
      ))}
    </ul>
  );
}

function VoucherDialog({ open, kind, reservationId, accounts, suggested, onClose, onDone }: { open: boolean; kind: "receipt" | "deposit"; reservationId: string; accounts: CashAccount[]; suggested: number; onClose: () => void; onDone: () => Promise<void> }) {
  const [amount, setAmount] = useState<number | null>(suggested || null); const [method, setMethod] = useState<PaymentMethod>("cash"); const [accountId, setAccountId] = useState(""); const [ref, setRef] = useState(""); const [note, setNote] = useState("");
  const [key, setKey] = useState(newIdempotencyKey());
  // 0054 (MONEY-03): a number already on another voucher is a warning — the operator confirms it, the owner sees it
  const [dupWarn, setDupWarn] = useState<string | null>(null);
  // review 2: a receipt larger than what is still due is allowed (it becomes guest credit) but only after the operator confirms that same amount
  const [overConfirmed, setOverConfirmed] = useState(false);
  const overBy = kind === "receipt" && amount != null && amount > Math.max(0, suggested) ? amount - Math.max(0, suggested) : 0;
  useEffect(() => { setOverConfirmed(false); }, [amount, open]);
  useEffect(() => { if (open) { setAmount(suggested || null); setKey(newIdempotencyKey()); setMethod("cash"); setRef(""); setNote(""); setDupWarn(null); } }, [open, suggested]);
  useEffect(() => { setDupWarn(null); }, [ref, method]);
  return (
    <Modal open={open} title={kind === "receipt" ? "سند قبض إقامة" : "سند قبض تأمين"} onClose={onClose}>
      <ActionForm onSubmit={async () => {
        if (!amount || amount <= 0) throw new Error("VALIDATION: amount");
        if (overBy > 0 && !overConfirmed) { setOverConfirmed(true); return; }
        if (METHOD_NEEDS_REFERENCE.includes(method) && !ref.trim()) throw new Error("VALIDATION: reference_required");
        try {
          await opsApi.createVoucher({ reservation_id: reservationId, kind, amount_halalas: amount, method, account_id: METHOD_ACCOUNT_KIND[method] ? accountId || undefined : undefined, reference: ref.trim() || undefined, note: note || undefined, idempotency_key: key, received_confirmed: true, ...(dupWarn ? { duplicate_reference_ok: true } : {}) });
        } catch (e) {
          if (!dupWarn && /DUPLICATE_REFERENCE/.test((e as Error).message ?? "")) { setDupWarn(toArabicError(e)); return; }
          throw e;
        }
        await onDone();
      }}>
        <p className="mb-3 text-xs text-ink-500">{kind === "receipt" ? "يُخصم من المتبقي على الإقامة." : "يُحتجز في دفتر التأمين المنفصل ولا يسدد الإقامة، ويُرد بعد فحص المغادرة. المقترح هو تأمين الفرع لكل وحدة."}</p>
        <div className="space-y-3">
          <Field label="المبلغ"><MoneyInput valueHalalas={amount} onChange={setAmount} /></Field>
          <PaymentFields method={method} setMethod={setMethod} accountId={accountId} setAccountId={setAccountId} reference={ref} setReference={setRef} accounts={accounts} verb="receive" deposit={kind === "deposit"} />
          <Field label="ملاحظة"><input className="input" value={note} onChange={(e) => setNote(e.target.value)} /></Field>
          
          {(dupWarn || (overBy > 0 && overConfirmed)) && <p className="rounded-xl bg-warning-500/10 px-3 py-2 text-sm text-warning-700" role={dupWarn ? undefined : "alert"} data-testid={dupWarn ? "duplicate-reference" : "overpay-warning"}>{dupWarn ? <>{dupWarn} يظهر هذا للمالك في «المراجعة».</> : <>المبلغ المُدخل {sar(amount ?? 0)} أكبر من المتبقي على الإقامة {sar(Math.max(0, suggested))}. سيصير الفرق {sar(overBy)} رصيدًا دائنًا للنزيل. اضغط «تأكيد المبلغ وحفظ السند» إن كان صحيحًا، أو صحّح المبلغ.</>}</p>}
        </div>
        <p className="mt-3 text-xs text-rai-ink-muted" data-testid="save-is-receipt-ack">بضغط «{dupWarn ? "تأكيد التسجيل رغم التكرار" : "حفظ السند"}» تُقرّ أنك استلمت المبلغ فعلًا.</p>
        <Submit label={dupWarn ? "تأكيد التسجيل رغم التكرار" : overBy > 0 && !overConfirmed ? "حفظ السند" : overBy > 0 ? "تأكيد المبلغ وحفظ السند" : "حفظ السند"} onCancel={onClose} />
      </ActionForm>
    </Modal>
  );
}

function RefundDialog({ open, kind, reservationId, accounts, available, payments, onClose, onDone }: { open: boolean; kind: "refund" | "deposit_refund" | "deposit_apply"; reservationId: string; accounts: CashAccount[]; available: number; payments: Voucher[]; onClose: () => void; onDone: () => Promise<void> }) {
  const [amount, setAmount] = useState<number | null>(null); const [method, setMethod] = useState<PaymentMethod>("cash"); const [accountId, setAccountId] = useState(""); const [ref, setRef] = useState(""); const [reason, setReason] = useState("");
  const [key, setKey] = useState(newIdempotencyKey());
  // 0054 (MONEY-06): the refund goes back against a payment, by its method by default; the amount is typed, not prefilled
  const [orig, setOrig] = useState(""); const [methodReason, setMethodReason] = useState("");
  const original = payments.find((x) => x.id === orig);
  const paymentsKey = payments.map((x) => x.id).join(",");
  useEffect(() => {
    if (!open) return;
    const last = payments[payments.length - 1];
    setAmount(kind === "refund" ? null : available); setKey(newIdempotencyKey()); setRef(""); setReason(""); setMethodReason("");
    setOrig(last?.id ?? ""); setMethod(((last?.method as PaymentMethod) ?? "cash")); setAccountId(last?.account_id ?? "");
  }, [open, available, paymentsKey]); // eslint-disable-line react-hooks/exhaustive-deps
  const otherMethod = kind === "refund" && !!original && original.method !== method;
  const titles = { refund: "استرداد من مقبوض الإقامة", deposit_refund: "رد تأمين", deposit_apply: "استخدام التأمين لتغطية رسوم" };
  return (
    <Modal open={open} title={titles[kind]} onClose={onClose}>
      <ActionForm onSubmit={async () => {
        if (!amount || amount <= 0) throw new Error("VALIDATION: amount");
        if (kind !== "deposit_apply" && METHOD_NEEDS_REFERENCE.includes(method) && !ref.trim()) throw new Error("VALIDATION: reference_required");
        if (otherMethod && !methodReason.trim()) throw new Error("REFUND_METHOD_DIFFERS");
        await opsApi.refund(kind === "deposit_apply"
          ? { reservation_id: reservationId, kind, amount_halalas: amount, reason: reason.trim(), idempotency_key: key }
          : { reservation_id: reservationId, kind, amount_halalas: amount, method, account_id: METHOD_ACCOUNT_KIND[method] ? accountId || undefined : undefined, reference: ref.trim() || undefined, reason: reason.trim(), idempotency_key: key,
              ...(kind === "refund" && original ? { original_voucher_id: original.id } : {}), ...(otherMethod ? { method_reason: methodReason.trim() } : {}) });
        await onDone();
      }}>
        <p className="mb-3 text-xs text-ink-500">المتاح: <span dir="ltr">{sar(available)}</span>. يمنع الخادم أي رد يتجاوزه حتى مع طلبين متزامنين.</p>
        <div className="space-y-3">
          <Field label="المبلغ"><MoneyInput valueHalalas={amount} onChange={setAmount} /></Field>
          {kind === "refund" && payments.length > 0 && (
            <Field label="الدفعة التي يُرد منها">
              <select className="input" value={orig} data-testid="refund-original" onChange={(e) => { setOrig(e.target.value); const x = payments.find((y) => y.id === e.target.value); if (x) { setMethod(x.method as PaymentMethod); setAccountId(x.account_id ?? ""); } }}>
                {payments.map((x) => <option key={x.id} value={x.id}>{x.number} — {PAYMENT_METHOD_LABELS[x.method as PaymentMethod] ?? x.method} — {sar(x.amount_halalas)}</option>)}
              </select>
            </Field>
          )}
          {kind !== "deposit_apply" && <PaymentFields method={method} setMethod={setMethod} accountId={accountId} setAccountId={setAccountId} reference={ref} setReference={setRef} accounts={accounts} verb="return" deposit={kind === "deposit_refund"} />}
          {otherMethod && <ReasonInput value={methodReason} onChange={setMethodReason} label="سبب الرد بطريقة غير طريقة الدفع (إلزامي)" placeholder="يظهر للمالك في «المراجعة»" />}
          <ReasonInput value={reason} onChange={setReason} />
        </div>
        <Submit label="تنفيذ" onCancel={onClose} />
      </ActionForm>
    </Modal>
  );
}

const NIGHT_BASIS_AR: Record<string, string> = { base: "أساسي", calendar: "التقويم", platform: "سعر المنصات", weekly: "أسبوعي", monthly: "شهري", manual: "يدوي", kept: "بنفس السعر", legacy: "سابق" };
/** The price of each night, fixed when it was booked (0030); removed nights stay listed, struck through, with why. */
function StayNights({ reservationId, version }: { reservationId: string; version: number }) {
  const [rows, setRows] = useState<StayNight[] | null>(null);
  useEffect(() => { let alive = true; ratesApi.nights(reservationId).then((x) => { if (alive) setRows(x ?? []); }, () => { if (alive) setRows([]); }); return () => { alive = false; }; }, [reservationId, version]);
  if (!rows || rows.length === 0) return null;
  return (
    <div className="mt-3 border-t border-ink-50 pt-3" data-testid="stay-nights">
      <h4 className="mb-1.5 text-xs font-semibold text-ink-600">ليالي الإقامة وأسعارها</h4>
      <div className="flex flex-wrap gap-1.5">
        {rows.map((n) => (
          <span key={n.night + n.status + (n.removed_at ?? "")} title={n.status === "removed" ? `أُزيلت: ${n.removed_reason ?? ""}` : NIGHT_BASIS_AR[n.basis] ?? n.basis}
            className={`rounded-lg border px-2 py-1 text-[12px] ${n.status === "removed" ? "border-ink-100 text-ink-400 line-through" : "border-ink-100 text-ink-600"}`}>
            <span dir="ltr">{n.night.slice(8, 10)}/{n.night.slice(5, 7)}</span> · {sar(n.price)} <span className="text-ink-400">{NIGHT_BASIS_AR[n.basis] ?? ""}</span>
          </span>
        ))}
      </div>
    </div>
  );
}

/** «رسم ضرر» (decision 5): a charge with its reason, taken from the deposit as far as it goes; what is left of the deposit
 *  is refunded on its own voucher. */
function DamageDialog({ open, reservationId, depositBalance, onClose, onDone }: { open: boolean; reservationId: string; depositBalance: number; onClose: () => void; onDone: () => Promise<void> }) {
  const [amount, setAmount] = useState<number | null>(null); const [desc, setDesc] = useState(""); const [reason, setReason] = useState(""); const [fromDeposit, setFromDeposit] = useState(true);
  const [key, setKey] = useState(newIdempotencyKey());
  useEffect(() => { if (open) { setAmount(null); setDesc(""); setReason(""); setFromDeposit(true); setKey(newIdempotencyKey()); } }, [open]);
  return (
    <Modal open={open} title="رسم ضرر" onClose={onClose}>
      <ActionForm onSubmit={async () => {
        if (!amount || amount <= 0) throw new Error("VALIDATION: amount");
        if (!reason.trim()) throw new Error("VALIDATION: reason");
        await stayApi.damage({ reservation_id: reservationId, amount_halalas: amount, description: desc.trim() || undefined, reason: reason.trim(), apply_deposit: fromDeposit, idempotency_key: key });
        await onDone();
      }}>
        <div className="space-y-3">
          <Field label="المبلغ"><MoneyInput valueHalalas={amount} onChange={setAmount} /></Field>
          <Field label="الوصف"><input className="input" value={desc} onChange={(e) => setDesc(e.target.value)} placeholder="مثال: كسر زجاج الطاولة" /></Field>
          <ReasonInput value={reason} onChange={setReason} />
          <label className="flex items-center gap-2 text-sm text-ink-700"><input type="checkbox" className="h-4 w-4" checked={fromDeposit} onChange={(e) => setFromDeposit(e.target.checked)} /> يُخصم من التأمين بقدر ما يكفي (المتاح <span dir="ltr">{sar(depositBalance)}</span>)</label>
        </div>
        <p className="mt-2 text-xs text-ink-400">يُضاف بند غرامة بسببه ولا يُعدَّل أي سند سابق؛ ما يبقى من التأمين يُرد بسند مستقل بعد الفحص.</p>
        <Submit label="حفظ رسم الضرر" onCancel={onClose} />
      </ActionForm>
    </Modal>
  );
}

function AdjustDialog({ open, reservationId, version, isMgr, onClose, onDone }: { open: boolean; reservationId: string; version: number; isMgr: boolean; onClose: () => void; onDone: () => Promise<void> }) {
  // decision 9: the supervisor discounts too, before arrival and within limits; the window says how much
  const [kind, setKind] = useState<"discount" | "adjustment" | "penalty" | "addon">("discount");
  const [allow, setAllow] = useState<DiscountAllowance | null>(null);
  useEffect(() => { if (!open) return; let alive = true; setAllow(null); ratesApi.allowance(reservationId).then((a) => { if (alive) setAllow(a); }, () => undefined); return () => { alive = false; }; }, [open, reservationId, version]); const [amount, setAmount] = useState<number | null>(null); const [desc, setDesc] = useState(""); const [reason, setReason] = useState("");
  return (
    <Modal open={open} title="تعديل إجمالي الحجز" onClose={onClose}>
      <ActionForm onSubmit={async () => { if (!amount) throw new Error("VALIDATION: amount"); await opsApi.adjustPrice(reservationId, kind, amount, desc, reason.trim(), version); await onDone(); }}>
        <div className="space-y-3">
          <Field label="النوع"><select className="input" value={kind} onChange={(e) => setKind(e.target.value as typeof kind)}>
            <option value="discount">خصم (يخفض الإجمالي)</option>{isMgr && <option value="adjustment">تسوية (موجبة أو سالبة)</option>}<option value="penalty">غرامة</option><option value="addon">إضافة</option>
          </select></Field>
          <Field label="المبلغ" hint={kind === "adjustment" ? "استخدم قيمة سالبة للتخفيض" : kind === "discount" && allow ? (allow.unlimited ? `حتى ${sar(allow.max)} (الإيجار ناقص الخصومات السابقة)` : allow.max > 0 ? `المسموح لك حتى ${sar(allow.max)} — ضمن ${allow.percent_bp / 100}% من الإيجار وبما لا ينزل تحت أدنى سعر لليلة` : allow.after_arrival ? "الخصم بعد الوصول للمالك أو المدير." : "لا يمكنك الخصم على هذا الحجز؛ يعتمده المالك أو المدير.") : undefined}><MoneyInput valueHalalas={amount} onChange={setAmount} min={kind === "adjustment" ? -100000000 : 0} /></Field>
          <Field label="الوصف"><input className="input" value={desc} onChange={(e) => setDesc(e.target.value)} /></Field>
          <ReasonInput value={reason} onChange={setReason} />
        </div>
        <p className="mt-2 text-xs text-ink-400">لا يُعدَّل أي سند سبق تحصيله؛ يُضاف بند جديد مع سبب ويُعاد حساب الإجمالي.</p>
        <Submit label="حفظ" onCancel={onClose} />
      </ActionForm>
    </Modal>
  );
}

function ServiceDialog({ open, reservationId, branchId, onClose, onDone }: { open: boolean; reservationId: string; branchId: string; onClose: () => void; onDone: () => Promise<void> }) {
  const [services, setServices] = useState<Array<{ id: string; name_ar: string; price_halalas: number; is_free: boolean; billing_unit: string; late_checkout_until: string | null }>>([]);
  const [svc, setSvc] = useState(""); const [qty, setQty] = useState(1); const [note, setNote] = useState("");
  useEffect(() => { if (open) setNote(""); }, [open]);
  useEffect(() => { if (!open) return; supabase.from("service_definitions").select("id, name_ar, price_halalas, is_free, billing_unit, late_checkout_until").eq("branch_id", branchId).eq("is_active", true).is("archived_at", null).order("name_ar").then(({ data }) => { setServices((data as typeof services) ?? []); setSvc((data?.[0] as { id: string } | undefined)?.id ?? ""); }); }, [open, branchId]);
  const s = services.find((x) => x.id === svc);
  return (
    <Modal open={open} title="إضافة خدمة" onClose={onClose}>
      <ActionForm onSubmit={async () => { if (!svc) throw new Error("SERVICE_NOT_AVAILABLE"); await opsApi.addService(reservationId, svc, qty, note.trim() || undefined); await onDone(); }}>
        {services.length === 0 ? <p className="text-sm text-ink-500">لا توجد خدمات معرّفة لهذا الفرع. أضفها من إدارة الخدمات.</p> : (
          <div className="space-y-3">
            <Field label="الخدمة"><select className="input" value={svc} onChange={(e) => setSvc(e.target.value)}>{services.map((x) => <option key={x.id} value={x.id}>{x.name_ar} — {x.is_free ? "مجانية" : sar(x.price_halalas)}</option>)}</select></Field>
            {s?.billing_unit === "quantity" && <Field label="الكمية"><NumberInput value={qty} onChange={(v) => setQty((v ?? 0))} /></Field>}
            {s?.late_checkout_until && <p className="rounded-lg bg-brand-50 px-3 py-2 text-xs text-brand-700">مغادرة متأخرة: ينتقل موعد مغادرة هذه الإقامة إلى الساعة <span dir="ltr">{s.late_checkout_until.slice(0, 5)}</span>.</p>}
            {/* 0053 (FRONT-04): a once-only service added a second time needs its reason here */}
            <Field label="ملاحظة أو سبب (اختياري)"><input className="input" value={note} maxLength={120} onChange={(e) => setNote(e.target.value)} placeholder="إلزامي إذا كانت الخدمة مضافة من قبل لهذا الحجز" data-testid="service-note" /></Field>
            <p className="text-xs text-ink-400">يُحفظ الاسم والسعر والضريبة لحظة الإضافة.</p>
          </div>
        )}
        <Submit label="إضافة" onCancel={onClose} />
      </ActionForm>
    </Modal>
  );
}

function ExtendDialog({ open, d, onClose, onDone }: { open: boolean; d: ReservationDetail; onClose: () => void; onDone: () => Promise<void> }) {
  const r = d.reservation;
  const { profile } = useAuth();
  // 0158 (amendment 1): an extension into a stop-sell night is refused; the owner or a manager may override with a recorded reason
  const canOverride = profile?.role === "owner" || profile?.role === "manager";
  const [date, setDate] = useState(r.check_out); const [mode, setMode] = useState<"keep_rate" | "reprice">("keep_rate"); const [reason, setReason] = useState("");
  const [restrBlocked, setRestrBlocked] = useState(false); const [ovReason, setOvReason] = useState("");
  const [ovBusy, setOvBusy] = useState(false); const [ovErr, setOvErr] = useState<string | null>(null);
  useEffect(() => { if (open) { setDate(r.check_out); setRestrBlocked(false); setOvReason(""); setOvErr(null); } }, [open, r.check_out]);
  const delta = Math.round((new Date(date).getTime() - new Date(r.check_out).getTime()) / 86400000);
  return (
    <Modal open={open} title="تغيير تاريخ المغادرة" onClose={onClose}>
      <ActionForm onSubmit={async () => { try { await opsApi.amendStay(r.id, date, mode, reason.trim(), r.version); await onDone(); } catch (e) { if (canOverride && /restriction_stop_sell/.test(String((e as Error)?.message ?? ""))) setRestrBlocked(true); throw e; } }}>
        <div className="space-y-3">
          <div className="grid grid-cols-2 gap-3 text-sm"><div><p className="text-xs text-ink-400">المغادرة الحالية</p><p dir="ltr">{r.check_out}</p></div><Field label="المغادرة الجديدة"><input type="date" className="input" dir="ltr" min={r.check_in} value={date} onChange={(e) => setDate(e.target.value)} /></Field></div>
          <Field label="التسعير"><select className="input" value={mode} onChange={(e) => setMode(e.target.value as typeof mode)}><option value="keep_rate">الإبقاء على سعر الليلة المتفق عليه ({sar(r.nightly_rate_halalas)})</option><option value="reprice">إعادة التسعير بالسعر الأساسي الحالي</option></select></Field>
          <ReasonInput value={reason} onChange={setReason} />
          <div className="rounded-xl bg-ink-50 p-3 text-xs text-ink-600">{delta > 0 ? `تمديد ${COUNT.night(delta)}: يُفحص تعارض الوحدة في الفترة المضافة أولًا، ثم يُضاف بند إيجار جديد ويُعاد حساب الإجمالي.` : delta < 0 ? `تقصير ${COUNT.night(-delta)}: تُضاف تسوية سالبة بقيمة الليالي المحذوفة.` : "لا تغيير."}</div>
          {restrBlocked && canOverride && (
            <div className="rounded-xl border border-rai-danger p-3" data-testid="extend-restriction-override">
              <Field label="سبب تجاوز قيد إيقاف البيع (إلزامي، يُسجَّل في سجل الإجراءات)">
                <input className="input" value={ovReason} maxLength={500} onChange={(e) => setOvReason(e.target.value)} data-testid="extend-override-reason" />
              </Field>
              <button type="button" disabled={ovBusy || ovReason.trim().length < 3} className="btn-outline mt-2 w-full border-rai-danger text-rai-danger" data-testid="extend-override-submit"
                onClick={async () => { setOvBusy(true); setOvErr(null); try { await opsApi.amendStayOverride({ reservation_id: r.id, new_check_out: date, pricing_mode: mode, reason: reason.trim(), expected_version: r.version, restriction_override_reason: ovReason.trim() }); await onDone(); } catch (e) { setOvErr(toArabicError(e)); } finally { setOvBusy(false); } }}>
                {ovBusy ? <Spinner className="h-4 w-4" /> : null} تمديد مع تجاوز القيد
              </button>
              {ovErr && <p className="mt-2 text-sm text-rai-danger" role="alert">{ovErr}</p>}
            </div>
          )}
        </div>
        <Submit label="تطبيق" onCancel={onClose} />
      </ActionForm>
    </Modal>
  );
}

function CompanyTaxDialog({ open, d, onClose, onDone }: { open: boolean; d: ReservationDetail; onClose: () => void; onDone: () => Promise<void> }) {
  const r = d.reservation;
  const cur = (r.company_address ?? {}) as Record<string, string>;
  const [vat, setVat] = useState(""); const [poBox, setPoBox] = useState(""); const [a, setA] = useState({ street: "", building_number: "", postal_code: "", city: "", district: "" });
  useEffect(() => { if (open) { setVat(String(r.company_vat_number ?? "")); setPoBox(String(r.company_po_box ?? "")); setA({ street: cur.street ?? "", building_number: cur.building_number ?? "", postal_code: cur.postal_code ?? "", city: cur.city ?? "", district: cur.district ?? "" }); } // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [open, r.id, r.version]);
  const anyAddr = Object.values(a).some((x) => x.trim());
  return (
    <Modal open={open} title="الرقم الضريبي وصندوق بريد الشركة" onClose={onClose}>
      <ActionForm onSubmit={async () => {
        const v = latinDigits(vat).replace(/\s/g, ""); checkVatNumber(v);
        let address: Record<string, string> | null = null;
        if (anyAddr) { const miss = checkBuyerAddress(a); if (miss.length) throw new Error("VALIDATION: " + miss.map((m) => BUYER_ADDRESS_LABELS_AR[m]).join("، ")); address = { street: a.street.trim(), building_number: latinDigits(a.building_number.trim()), postal_code: latinDigits(a.postal_code.trim()), city: a.city.trim(), district: a.district.trim(), country_code: "SA" }; }
        const pb = checkPoBox(poBox);
        await opsApi.setCompanyTax(r.id, v || null, address, pb || null, r.version); await onDone();
      }}>
        <div className="space-y-3" data-testid="company-tax-form">
          <Field label="الرقم الضريبي (15 رقمًا يبدأ وينتهي بـ 3)"><input className="input" dir="ltr" inputMode="numeric" value={vat} data-testid="company-vat" onChange={(e) => setVat(e.target.value)} /></Field>
          <Field label="صندوق البريد"><input className="input" dir="ltr" inputMode="numeric" value={poBox} data-testid="company-po-box" onChange={(e) => setPoBox(e.target.value)} /></Field>
          <div className="grid grid-cols-2 gap-3">
            <Field label="اسم الشارع"><input className="input" value={a.street} onChange={(e) => setA({ ...a, street: e.target.value })} /></Field>
            <Field label="رقم المبنى (4 أرقام)"><input className="input" dir="ltr" inputMode="numeric" value={a.building_number} onChange={(e) => setA({ ...a, building_number: e.target.value })} /></Field>
            <Field label="الرمز البريدي (5 أرقام)"><input className="input" dir="ltr" inputMode="numeric" value={a.postal_code} onChange={(e) => setA({ ...a, postal_code: e.target.value })} /></Field>
            <Field label="المدينة"><input className="input" value={a.city} onChange={(e) => setA({ ...a, city: e.target.value })} /></Field>
            <Field label="الحي"><input className="input" value={a.district} onChange={(e) => setA({ ...a, district: e.target.value })} /></Field>
          </div>
          <p className="text-xs text-rai-ink-muted">اتركها فارغة لمسح البيانات. العنوان إما كاملًا أو فارغًا.</p>
        </div>
        <Submit label="حفظ" onCancel={onClose} />
      </ActionForm>
    </Modal>
  );
}

function SwitchDialog({ open, d, onClose, onDone }: { open: boolean; d: ReservationDetail; onClose: () => void; onDone: () => Promise<void> }) {
  const r = d.reservation;
  const today = todayISO();
  const [effective, setEffective] = useState(today > r.check_in ? today : r.check_in); const [room, setRoom] = useState(""); const [reason, setReason] = useState("");
  // 0158 (amendment 1): a type change into a stop-sell night is refused; the owner or a manager may override with a recorded reason
  const { profile } = useAuth(); const canOverride = profile?.role === "owner" || profile?.role === "manager";
  const [restrBlocked, setRestrBlocked] = useState(false); const [ovReason, setOvReason] = useState("");
  const [ovBusy, setOvBusy] = useState(false); const [ovErr, setOvErr] = useState<string | null>(null);
  useEffect(() => { if (open) { setRestrBlocked(false); setOvReason(""); setOvErr(null); } }, [open]);
  const [rooms, setRooms] = useState<Array<{ room_id: string; room_number: string; category_id: string; category_name: string; cleanliness: string; status: string }>>([]);
  useEffect(() => { if (!open) return; opsApi.availableRooms(r.branch_id, effective, r.check_out, null, r.id).then((x) => setRooms(x.filter((y) => y.room_id !== r.room_id))).catch(() => setRooms([])); }, [open, effective, r.branch_id, r.check_out, r.id, r.room_id]);
  // B5 (0048): before check-in, a unit of another type re-prices the nights from the effective day (not a stay the platform collected)
  const chosen = rooms.find((x) => x.room_id === room);
  const beforeArrival = r.status === "confirmed" || r.status === "pending_verification";
  const otherType = !!chosen && chosen.category_id !== r.room_category_id;
  const reprices = beforeArrival && otherType;   // a platform-collected stay too (the owner's decision, 30 Oct)
  const [price, setPrice] = useState<{ old: number; next: number } | null>(null);
  useEffect(() => {
    setPrice(null); if (!open || !reprices || !chosen) return; let live = true;
    // a part of the stay is priced by the calendar only (no weekly or monthly price), exactly as the server books it
    Promise.all([ratesApi.nights(r.id), opsApi.quote(r.branch_id, chosen.category_id, effective, r.check_out, null, 0, (r.source_id as string | null) ?? null, effective === r.check_in)])
      .then(([nights, q]) => { if (!live || nights == null) return; const old = nights.filter((n) => n.status === "active" && n.night >= effective && n.night < r.check_out).reduce((s, n) => s + n.price, 0); setPrice({ old, next: q.rent_gross ?? q.rent }); })
      .catch(() => live && setPrice(null));
    return () => { live = false; };
  }, [open, reprices, chosen, effective, r.id, r.branch_id, r.check_out, r.check_in, r.source_id]);
  return (
    <Modal open={open} title="تبديل الوحدة" onClose={onClose}>
      <ActionForm onSubmit={async () => { if (!room) throw new Error("ROOM_NOT_FOUND"); try { await opsApi.switchRoom(r.id, room, effective, reason.trim(), r.version); await onDone(); } catch (e) { if (canOverride && /restriction_stop_sell/.test(String((e as Error)?.message ?? ""))) setRestrBlocked(true); throw e; } }}>
        <div className="space-y-3">
          <p className="text-sm text-ink-600">الوحدة الحالية: <b>{d.room?.room_number ?? "—"}</b></p>
          {effective >= r.check_out && <Notice kind="warning" testId="switch-outside-period">تاريخ السريان يجب أن يسبق تاريخ المغادرة؛ لا يمكن تبديل الوحدة في آخر يوم، اختر تاريخًا أبكر.</Notice>}
          <Field label="تاريخ السريان"><input type="date" className="input" dir="ltr" min={r.check_in} max={r.check_out} value={effective} onChange={(e) => setEffective(e.target.value)} /></Field>
          <Field label="الوحدة الجديدة (متاحة لبقية الفترة)"><select className="input" value={room} onChange={(e) => setRoom(e.target.value)}><option value="">اختر</option>{rooms.map((x) => <option key={x.room_id} value={x.room_id}>{x.room_number} · {x.category_name} · {CLEANLINESS_LABELS[x.cleanliness]}</option>)}</select></Field>
          <ReasonInput value={reason} onChange={setReason} />
          {reprices && (
            <div className="space-y-2 rounded-xl border border-warning-500/30 bg-warning-500/10 p-3 text-sm text-warning-700" data-testid="switch-reprice">
              <p>الوحدة من نوع آخر ({chosen?.category_name}): يُعاد تسعير الليالي من {effective} بأسعار النوع الجديد، ويظهر الفرق في بنود الحجز{r.platform_collects === true ? "؛ قبضت المنصة المبلغ، فيبقى سندها ويظهر الفرق مستحقًا على النزيل أو له" : ""}.</p>
              {price && (
                <AmountGrid>
                  <AmountBox label="سعر الليالي الحالي" value={sar(price.old)} />
                  <AmountBox label="بسعر النوع الجديد" value={sar(price.next)} />
                  <AmountBox label="الفرق" value={(price.next - price.old > 0 ? "+" : "") + sar(price.next - price.old)} tone={price.next > price.old ? "text-danger-600" : price.next < price.old ? "text-success-600" : undefined} testId="switch-price-delta" />
                </AmountGrid>
              )}
            </div>
          )}
          <div className="rounded-xl bg-ink-50 p-3 text-xs text-ink-600">يُغلق تخصيص الوحدة القديمة عند تاريخ السريان ويُفتح تخصيص جديد (التاريخ محفوظ). أثناء الإقامة: تتحول القديمة إلى «تحتاج تنظيفًا» ويتغير رمزها، ويُسلَّم رمز الجديدة خطوةً مستقلة إن كان لها صندوق، أو مفتاحها في الاستقبال، وعند تغيير النوع قبل الوصول يُعاد تسعير الليالي من تاريخ السريان ويظهر الفرق في بنود الحجز.</div>
          {restrBlocked && canOverride && (
            <div className="rounded-xl border border-rai-danger p-3" data-testid="switch-restriction-override">
              <Field label="سبب تجاوز قيد إيقاف البيع (إلزامي، يُسجَّل في سجل الإجراءات)">
                <input className="input" value={ovReason} maxLength={500} onChange={(e) => setOvReason(e.target.value)} data-testid="switch-override-reason" />
              </Field>
              <button type="button" disabled={ovBusy || ovReason.trim().length < 3} className="btn-outline mt-2 w-full border-rai-danger text-rai-danger" data-testid="switch-override-submit"
                onClick={async () => { setOvBusy(true); setOvErr(null); try { await opsApi.switchRoomOverride({ reservation_id: r.id, room_id: room, effective_date: effective, reason: reason.trim(), expected_version: r.version, restriction_override_reason: ovReason.trim() }); await onDone(); } catch (e) { setOvErr(toArabicError(e)); } finally { setOvBusy(false); } }}>
                {ovBusy ? <Spinner className="h-4 w-4" /> : null} تبديل مع تجاوز القيد
              </button>
              {ovErr && <p className="mt-2 text-sm text-rai-danger" role="alert">{ovErr}</p>}
            </div>
          )}
        </div>
        <Submit label="تبديل" onCancel={onClose} />
      </ActionForm>
    </Modal>
  );
}

const ACTION_LABELS: Record<string, string> = {
  "reservation.created": "إنشاء الحجز", "reservation.departure_changed": "تغيير تاريخ المغادرة", "reservation.room_switched": "تبديل الوحدة", "reservation.total_changed": "تعديل إجمالي الحجز",
  "reservation.service_added": "إضافة خدمة", "reservation.cancelled": "إلغاء الحجز", "reservation.no_show": "عدم حضور", "voucher.receipt_created": "سند قبض", "voucher.deposit_created": "قبض تأمين",
  "voucher.refund_created": "استرداد", "voucher.deposit_refund_created": "رد تأمين", "voucher.deposit_apply_created": "تغطية من التأمين", "voucher.cancelled": "إلغاء سند", "invoice.issued": "إصدار فاتورة", "invoice.cancelled": "إلغاء فاتورة",
  "reservation.checked_in": "تسجيل الوصول", "reservation.checked_out": "تسجيل المغادرة", "reservation.shomoos_registered": "تسجيل شموس", "reservation.shomoos_accepted": "قبول شموس",
  "reservation.inspected": "فحص المغادرة", "reservation.damage_charged": "رسم ضرر", "reservation.payment_exception": "سبب استمرار مع ليلة غير مدفوعة", "reservation.check_in_undone": "تراجع عن تسجيل الوصول",
  "reservation.stay_reopened": "إعادة فتح الإقامة", "reservation.cancel_undone": "تراجع عن الإلغاء", "reservation.closed": "إغلاق الإقامة", "reservation.unclosed": "العودة إلى «غادر»",
  assign_room: "تخصيص وحدة", checkout: "مغادرة", confirm_payment: "تأكيد سداد", approve_checkin: "اعتماد الدخول", deliver_access_code: "تسليم رمز الدخول", approve_identity: "اعتماد الهوية", reject_identity: "رفض الهوية", confirm_gov_registration: "تأكيد التسجيل النظامي",
};
