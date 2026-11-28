import { TimeInput } from "../../components/TimeInput";
import { NationalityField } from "../../components/NationalityField";
import { useEffect, useMemo, useState } from "react";
import { useNavigate } from "react-router-dom";
import { ArrowLeft, CalendarPlus, Calculator, Plus, X, Users, Search, ShieldBan, UserCheck } from "lucide-react";
import { supabase } from "../../lib/supabase";
import { useAuth } from "../../lib/auth";
import { useBranchQuery, must } from "../../lib/useBranchQuery";
import { opsApi, guestProfileApi, toArabicError, type Quote, type PriceRun, type GuestProfileRow, type StayRestrictionViolation } from "../../lib/api";
import { Stars } from "../../components/Guests";
import { Card, SectionTitle, ErrorBanner, Spinner, LoadErrorCard } from "../../components/ui";
import { Field, MoneyInput, Toggle } from "../../components/forms";
import { BranchPicker } from "../../components/BranchPicker";
import { formatCurrency, todayISO } from "../../lib/utils";
import { checkPersonName, checkPhone, fieldError, latinDigits } from "../../lib/validation";
import { checkVatNumber, checkPoBox } from "../../lib/buyerTax";
import { saveCompanyTaxAfterCreate } from "../../lib/companyTaxSave";
import { VALIDATION_AR } from "../../lib/api";
import { CLEANLINESS_LABELS } from "../../lib/types";
import { DateRangePicker } from "../../components/DateRangePicker";
const MAX_NIGHTS = 30;

interface Cat { id: string; name_ar: string; base_capacity: number; max_capacity: number; base_price_halalas: number }
interface Src { id: string; name: string; kind: string; external_reference_required: boolean }

interface Options { cats: Cat[]; sources: Src[] }
const NO_OPTIONS: Options = { cats: [], sources: [] };

const addDays = (d: string, n: number) => { const x = new Date(d + "T00:00:00Z"); x.setUTCDate(x.getUTCDate() + n); return x.toISOString().slice(0, 10); };

export default function StaffReservationNew() {
  const navigate = useNavigate();
  const { profile, can, canFull } = useAuth();
  // a rate below the quote stays the owner's and the manager's (0030); the discount follows the matrix (decision 71)
  const isMgr = profile?.role === "owner" || profile?.role === "manager";
  // decision 9: the supervisor discounts too, within the branch's percentage and the type's minimum (the quote says how much)
  const canDiscount = can("disc.before") || can("disc.after");
  // G24 (decision 40): the unit types of the ACTIVE branch; booking sources are organisation-wide
  const opts = useBranchQuery<Options>(async (branchId) => {
    const [c, s] = await Promise.all([
      supabase.from("room_categories").select("id, name_ar, base_capacity, max_capacity, base_price_halalas").eq("branch_id", branchId).is("archived_at", null).eq("is_active", true).order("sort_order"),
      supabase.from("booking_sources").select("id, name, kind, external_reference_required").eq("is_active", true).is("archived_at", null).order("name"),
    ]);
    return { cats: must(c) as Cat[], sources: must(s) as Src[] };
  }, [], NO_OPTIONS);
  const { cats, sources } = opts.data; const branchId = opts.branchId;
  const [f, setF] = useState({ check_in: todayISO(), check_out: addDays(todayISO(), 1), category_id: "", room_id: "", source_id: "", external_ref: "", guest_name: "", guest_phone: "", nationality: "", adults: 1, companions: 0, booking_type: "individual", company_name: "", company_vat: "", company_po_box: "", visit_purpose: "", notes: "", confirm: true, override: false, nightly_rate: null as number | null, discount: 0, discount_reason: "",
    // decision 4: a platform's booking says who collects and the day it was booked there
    platform_collects: null as boolean | null, platform_booked_on: todayISO() });
  // IX-05: what is typed survives a reload (a draft in this tab only, per branch), and leaving the page asks first
  const draftKey = profile?.id && profile.organization_id && branchId ? `zaaer:new-reservation:${profile.id}:${profile.organization_id}:${branchId}` : null;
  const [draft, setDraft] = useState<typeof f | null>(null);
  const typed = !!(f.guest_name.trim() || f.guest_phone.trim() || f.notes.trim() || f.external_ref.trim());
  useEffect(() => {
    try { sessionStorage.removeItem(`zaaer:new-reservation:${branchId ?? ""}`); if (!draftKey) { setDraft(null); return; } const raw = sessionStorage.getItem(draftKey); setDraft(raw ? JSON.parse(raw) : null); } catch { setDraft(null); }
  }, [draftKey]);
  useEffect(() => {
    if (!typed || !draftKey) return;
    const t = window.setTimeout(() => { try { sessionStorage.setItem(draftKey, JSON.stringify(f)); } catch { /* storage off */ } }, 400);
    const warn = (e: BeforeUnloadEvent) => { e.preventDefault(); e.returnValue = ""; };
    window.addEventListener("beforeunload", warn);
    return () => { window.clearTimeout(t); window.removeEventListener("beforeunload", warn); };
  }, [f, typed, draftKey]);
  const clearDraft = () => { try { if (draftKey) sessionStorage.removeItem(draftKey); } catch { /* storage off */ } setDraft(null); };
  // decision 2: the guest profile — chosen from the search, matched by phone on the server, or a new one
  const [guest, setGuest] = useState<GuestProfileRow | null>(null);
  const [newProfile, setNewProfile] = useState(false);
  const [profileQ, setProfileQ] = useState("");
  const [profileHits, setProfileHits] = useState<GuestProfileRow[]>([]);
  useEffect(() => {
    const q = profileQ.trim(); if (q.length < 2) { setProfileHits([]); return; }
    let alive = true; const t = setTimeout(() => guestProfileApi.list({ q, limit: 8 }).then((r) => { if (alive) setProfileHits(r.rows); }).catch(() => { if (alive) setProfileHits([]); }), 250);
    return () => { alive = false; clearTimeout(t); };
  }, [profileQ]);
  // Zaaer parity (0011): companions by name, extra units in the same booking (one reservation per unit, created atomically)
  const [companionRows, setCompanionRows] = useState<Array<{ full_name: string; relationship: string }>>([]);
  const [extraUnits, setExtraUnits] = useState<Array<{ category_id: string; adults: number; companions: number }>>([]);
  const [step, setStep] = useState<1 | 2 | 3>(1);
  const [times, setTimes] = useState({ arrival: "", departure: "" });
  const [quote, setQuote] = useState<Quote | null>(null);
  // why the quote was refused (an excessive discount, a price that cannot be computed): said at the field, not only in the banner
  const [quoteError, setQuoteError] = useState<string | null>(null);
  const [reasonTried, setReasonTried] = useState(false);
  const [rooms, setRooms] = useState<Array<{ room_id: string; room_number: string; status: string; cleanliness: string; block_name: string | null }>>([]);
  const [error, setError] = useState<string | null>(null); const [busy, setBusy] = useState(false);

  // Branch-scoped choices never carry over to another branch: the unit type, the unit and the extra units are reset
  // whenever the branch's options change (a branch switch clears them first); the source stays if it still exists.
  useEffect(() => {
    setF((p) => ({ ...p, category_id: cats[0]?.id ?? "", room_id: "",
      source_id: sources.some((x) => x.id === p.source_id) ? p.source_id : (sources.find((x) => x.kind === "direct")?.id ?? sources[0]?.id ?? "") }));
    setExtraUnits([]);
  }, [cats, sources]);

  // FRONT-08: a stay already over is a late entry — the owner, a manager or a supervisor, with a reason
  const [lateReason, setLateReason] = useState("");
  const pastStay = f.check_out <= todayISO();
  const canLate = ["owner", "manager", "supervisor"].includes(profile?.role ?? "");
  const setNights = (n: number) => setF((x) => ({ ...x, check_out: addDays(x.check_in, Math.max(1, Math.min(MAX_NIGHTS, n))) }));
  const nights = useMemo(() => Math.max(0, Math.round((new Date(f.check_out).getTime() - new Date(f.check_in).getTime()) / 86400000)), [f.check_in, f.check_out]);
  const source = sources.find((s) => s.id === f.source_id);
  const cat = cats.find((c) => c.id === f.category_id);

  // 0158 (tranche 1): the stay restrictions these dates break — the server (quote) is the authority, the key missing on an old server means none
  const [ovReason, setOvReason] = useState(""); const [ovTried, setOvTried] = useState(false);
  const restrViolations = quote?.restrictions ?? [];
  const restrMode = quote?.restriction_mode ?? "block";
  const restrCanOverride = quote?.can_override === true;
  // a violating stay on a DIRECT source: everyone is blocked from the normal save; the owner's or manager's override is its own action
  const restrBlocked = restrViolations.length > 0 && restrMode !== "record_and_review";

  // live quote + availability from the server (the browser never computes prices)
  useEffect(() => {
    // a unit type that is not one of the active branch's (a branch switch in progress) is never quoted
    if (!branchId || !cats.some((c) => c.id === f.category_id) || nights <= 0) { setQuote(null); setRooms([]); return; }
    let alive = true;
    (async () => {
      try {
        const [q, r] = await Promise.all([
          opsApi.quote(branchId, f.category_id, f.check_in, f.check_out, f.override ? f.nightly_rate : null, canDiscount ? f.discount : 0, f.source_id || null),
          opsApi.availableRooms(branchId, f.check_in, f.check_out, f.category_id),
        ]);
        if (!alive) return; setQuote(q); setRooms(r); setError(null); setQuoteError(null);
        if (f.room_id && !r.some((x) => x.room_id === f.room_id)) setF((p) => ({ ...p, room_id: "" }));
      } catch (e) { if (alive) { setQuote(null); setError(toArabicError(e)); setQuoteError(toArabicError(e)); } }
    })();
    return () => { alive = false; };
  }, [branchId, cats, f.category_id, f.check_in, f.check_out, f.override, f.nightly_rate, f.discount, f.source_id, nights, canDiscount]); // eslint-disable-line react-hooks/exhaustive-deps

  // 0154: a warning, never a block: the same guest already has a booking of this unit type on these dates
  const [similar, setSimilar] = useState<{ internal_ref: string; same_phone: boolean; same_name: boolean }[]>([]);
  const [similarFailed, setSimilarFailed] = useState(false);   // the check itself failed: not the same as "no similar booking"
  useEffect(() => {
    if (!branchId || !f.category_id || nights <= 0 || (!f.guest_name.trim() && !f.guest_phone.trim())) { setSimilar([]); setSimilarFailed(false); return; }
    let alive = true;
    const t = window.setTimeout(() => {
      opsApi.similarBookings({ branch_id: branchId, category_id: f.category_id, check_in: f.check_in, check_out: f.check_out, guest_name: f.guest_name, guest_phone: f.guest_phone || null })
        .then((r) => { if (alive) { setSimilar(r.items); setSimilarFailed(false); } }).catch(() => { if (alive) { setSimilar([]); setSimilarFailed(true); } });
    }, 400);
    return () => { alive = false; window.clearTimeout(t); };
  }, [branchId, f.category_id, f.check_in, f.check_out, f.guest_name, f.guest_phone, nights]);

  async function submit(restrictionOverride?: string) {
    // the server also refuses a discount without its reason; say it here, at the field, and move there
    if (canDiscount && f.discount > 0 && !f.discount_reason.trim()) {
      setReasonTried(true); setError(null);
      window.setTimeout(() => { const el = document.getElementById("discount-reason"); if (el) { el.scrollIntoView({ block: "center", behavior: "smooth" }); el.focus({ preventScroll: true }); } }, 30);
      return;
    }
    setBusy(true); setError(null);
    try {
      const named = companionRows.filter((c) => c.full_name.trim()).map((c) => ({ full_name: c.full_name.trim(), relationship: c.relationship.trim() || null }));
      const main = { category_id: f.category_id, room_id: f.room_id || null, adults: f.adults, companions: Math.max(f.companions, named.length), companions_details: named, nightly_rate_halalas: f.override ? f.nightly_rate : null };
      const r = await opsApi.createReservation({ branch_id: branchId, ...main, check_in: f.check_in, check_out: f.check_out, source_id: f.source_id, external_ref: f.external_ref || null,
        ...(pastStay ? { late_entry_reason: lateReason.trim() } : {}),
        arrival_time: times.arrival || null, departure_time: times.departure || null,
        ...(source?.kind === "external" ? { platform_collects: f.platform_collects, platform_booked_on: f.platform_booked_on } : {}),
        guest_profile_id: guest?.id ?? null, new_profile: newProfile,
        guest_name: f.guest_name, guest_phone: f.guest_phone || null, nationality: f.nationality || null, booking_type: f.booking_type, company_name: f.company_name || null, visit_purpose: f.visit_purpose || null,
        notes: f.notes || null, confirm: f.confirm, discount_halalas: canDiscount ? f.discount : 0, discount_reason: f.discount_reason || null,
        // 0158 (amendment 1): the owner's or manager's override — only ever sent from the explicit override action
        ...(restrictionOverride ? { restriction_override_reason: restrictionOverride } : {}),
        ...(extraUnits.length > 0 ? { units: [main, ...extraUnits.map((u) => ({ category_id: u.category_id, room_id: null, adults: u.adults, companions: u.companions, companions_details: [], nightly_rate_halalas: null, discount_halalas: 0 }))] } : {}) });
      // company VAT number and P.O. box (owner, manager, supervisor): saved right after the booking exists, through the same
      // version-guarded setter the Stay tab uses. The booking is never lost if this second call fails.
      if (companyTaxVisible && (vatClean || poBoxClean)) {
        const ids = (r as unknown as { ids?: string[] }).ids ?? [r.id];
        const out = await saveCompanyTaxAfterCreate(ids, vatClean, poBoxClean, opsApi);
        if (out.failed.length) { clearDraft(); navigate(`/staff/reservations/${r.id}`, { state: { companyTaxNotice: `تم إنشاء الحجز، لكن تعذّر حفظ الرقم الضريبي أو صندوق البريد على ${out.failed.length} من ${ids.length} حجز: ${toArabicError(out.failed[0].error)}. أضفهما من تبويب الإقامة في صفحة الحجز.` } }); return; }
      }
      clearDraft();
      navigate(`/staff/reservations/${r.id}`);
    } catch (e) { setError(toArabicError(e)); } finally { setBusy(false); }
  }

  const namedCompanions = companionRows.filter((c) => c.full_name.trim()).length;
  // 0047: the server refuses these too; the form says so while typing (an untouched empty phone is not shouted at)
  // User rule, 25 Nov 12:32 voice note (name must be two-part; 2 letters per part agreed at 13:16-13:17): the main guest name has at least two parts; checkPersonName covers each part
  const nameErr = fieldError(() => { checkPersonName(f.guest_name); if (f.guest_name.trim() && f.guest_name.trim().split(/\s+/).filter(Boolean).length < 2) throw new Error("VALIDATION: booking_name_two_parts"); }, VALIDATION_AR);
  const companyTaxVisible = f.booking_type === "company" && canFull("voucher.correct");   // the same gate as the Stay tab button
  const vatClean = companyTaxVisible ? latinDigits(f.company_vat ?? "").replace(/\s/g, "") : "";
  const poBoxClean = companyTaxVisible ? (f.company_po_box ?? "").trim() : "";
  const vatErr = vatClean ? fieldError(() => checkVatNumber(vatClean), { ...VALIDATION_AR, vat_number_format: "الرقم الضريبي 15 رقمًا يبدأ وينتهي بـ 3" } as typeof VALIDATION_AR) : null;
  const poBoxErr = poBoxClean ? fieldError(() => checkPoBox(poBoxClean), { po_box: "صندوق البريد لا يقبل أسطرًا جديدة" }) : null;
  const phoneErr = f.guest_phone.trim() ? fieldError(() => checkPhone(f.guest_phone, false), VALIDATION_AR) : null;
  const companionErr = companionRows.map((c) => fieldError(() => checkPersonName(c.full_name), VALIDATION_AR));
  const guestDataOk = !nameErr && !phoneErr && companionErr.every((x) => !x) && (!!guest || !!f.guest_phone.trim());
  const capacityOk = (cat ? f.adults + Math.max(f.companions, namedCompanions) <= cat.max_capacity : true)
    && extraUnits.every((u) => { const c = cats.find((x) => x.id === u.category_id); return !c || u.adults + u.companions <= c.max_capacity; });
  // 6.8 (U9): a disabled create button always says why (the first missing condition, in the order the form is filled)
  const blockReason: string | null =
    nights <= 0 ? "اختر تاريخ وصول ومغادرة صحيحين (ليلة واحدة على الأقل)."
    : restrBlocked ? "التواريخ المختارة تخالف قيد إقامة لهذا النوع — التفاصيل في الرسالة الحمراء."
    : !f.guest_name.trim() ? "اكتب اسم النزيل."
    : !guestDataOk ? "أكمل بيانات النزيل (الجوال) أو صحّح الخطأ الظاهر تحت الحقل."
    : vatErr || poBoxErr ? "صحّح الرقم الضريبي أو صندوق البريد."
    : !capacityOk ? "عدد النزلاء يتجاوز سعة نوع الوحدة، قلّل العدد أو اختر نوعًا أوسع."
    : pastStay && !canLate ? "الإقامة في الماضي وصلاحيتك لا تسمح بالتسجيل المتأخر."
    : pastStay && !lateReason.trim() ? "اكتب سبب التسجيل المتأخر."
    : source?.kind === "external" && f.platform_collects == null ? "حدّد من يحصّل المبلغ: المنصة أم الفندق."
    : !quote && quoteError && canDiscount && f.discount > 0 ? "الخصم غير مقبول: راجع الرسالة تحت حقل الخصم."
    : !quote ? "لا يوجد سعر محسوب لهذه الفترة بعد، تحقق من النوع والتواريخ."
    : null;
  const step1Ok = nights > 0 && !!f.category_id && (!pastStay || (canLate && !!lateReason.trim()));
  const step2Ok = !!f.guest_name.trim() && guestDataOk && capacityOk;
  // «التالي» with a problem: say what and where, mark the field and move to it (never just stop)
  const [tried, setTried] = useState(false);
  const showMissing = () => {
    setTried(true);
    window.setTimeout(() => {
      const el = document.querySelector<HTMLElement>('[data-wizard-step] [aria-invalid="true"]');
      if (el) { el.scrollIntoView({ block: "center", behavior: "smooth" }); el.focus({ preventScroll: true }); }
    }, 50);
  };
  useEffect(() => { setTried(false); }, [step]);
  const nameShown = nameErr ?? (tried && !f.guest_name.trim() ? "اكتب اسم النزيل." : null);
  const phoneShown = phoneErr ?? (tried && !guest && !f.guest_phone.trim() ? "الجوال مطلوب." : null);
  const maxCap = cat?.max_capacity ?? 1;
  useEffect(() => { // a smaller unit type brings the counts down to what it can hold
    setF((x) => { const a = Math.min(Math.max(x.adults, 1), maxCap); const c = Math.min(x.companions, Math.max(0, maxCap - a)); return a === x.adults && c === x.companions ? x : { ...x, adults: a, companions: c }; });
  }, [maxCap]);
  return (
    <div>
      <button onClick={() => navigate("/staff/reservations")} className="mb-4 inline-flex items-center gap-1.5 text-sm text-ink-400 hover:text-ink-600"><ArrowLeft className="h-4 w-4" /> الحجوزات</button>
      <SectionTitle title="حجز جديد" subtitle="يتحقق الخادم من التوفر والسعة والسعر لحظة التأكيد" action={<BranchPicker />} />
      {opts.error && <div className="mb-4"><LoadErrorCard message={opts.error} onRetry={opts.reload} /></div>}
      {error && <div className="mb-4"><ErrorBanner message={error} /></div>}
      {draft && !typed && (draft.guest_name || draft.guest_phone) && (
        <div className="mb-4 flex flex-wrap items-center gap-2 rounded-xl bg-brand-50 px-3 py-2 text-sm text-brand-700" data-testid="reservation-draft">
          مسودة لم تُحفظ{draft.guest_name ? ` باسم ${draft.guest_name}` : ""}.
          <button type="button" className="btn-primary px-3 py-1 text-xs" onClick={() => { setF(draft); setDraft(null); }}>استعادة المسودة</button>
          <button type="button" className="btn-ghost px-3 py-1 text-xs" onClick={clearDraft}>تجاهلها</button>
        </div>
      )}
      <ol className="mb-4 grid grid-cols-2 gap-2 text-sm min-[320px]:flex" aria-label="خطوات الحجز" data-testid="wizard-steps">
        {STEPS.map((t, i) => (
          <li key={t} className={`flex-1 rounded-xl px-3 py-2 text-center ${step === i + 1 ? "bg-brand-600 font-semibold text-white" : "bg-ink-100 text-ink-600"}`} aria-current={step === i + 1 ? "step" : undefined}>{i + 1} · {t}</li>
        ))}
      </ol>
      <form onSubmit={(e) => { e.preventDefault(); submit(); }} className="grid gap-4 lg:grid-cols-3">
        <div data-wizard-step className={step === 3 ? "space-y-4 lg:col-span-2" : "space-y-4 lg:col-span-3"}>
          <div hidden={step !== 1} data-testid="step-1"><Card>
            <h2 className="mb-3 font-semibold text-ink-800">المدة والوحدة</h2>
            <div className="grid gap-3 sm:grid-cols-3">
              <Field label="الوصول"><DateRangePicker single label="الوصول" from={f.check_in} to={f.check_in} onChange={(a) => setF({ ...f, check_in: a, check_out: f.check_out <= a ? addDays(a, 1) : f.check_out > addDays(a, MAX_NIGHTS) ? addDays(a, MAX_NIGHTS) : f.check_out })} /></Field>
              <Field label="المغادرة"><DateRangePicker single label="المغادرة" from={f.check_out} to={f.check_out} min={addDays(f.check_in, 1)} max={addDays(f.check_in, MAX_NIGHTS)} onChange={(a) => setF({ ...f, check_out: a })} /></Field>
              <Field label="الليالي">
                <div className="flex items-center justify-center gap-2" role="group" aria-label="عدد الليالي" data-testid="nights-stepper">
                  <button type="button" className="btn-outline min-h-[44px] min-w-[44px] px-0 text-xl" aria-label="ليلة أقل" disabled={nights <= 1} onClick={() => setNights(Math.min(MAX_NIGHTS, nights - 1))}>−</button>
                  <output className="min-w-[3rem] text-center text-lg font-semibold tabular-nums" dir="ltr" aria-live="polite" data-testid="nights-value">{nights}</output>
                  <button type="button" className="btn-outline min-h-[44px] min-w-[44px] px-0 text-xl" aria-label="ليلة أكثر" disabled={nights >= MAX_NIGHTS} onClick={() => setNights(Math.max(1, nights + 1))}>+</button>
                </div>
              </Field>
              <Field label="وقت الوصول المتوقع" hint="فارغ = موعد الفرع"><TimeInput clearable label="وقت الوصول المتوقع" value={times.arrival} onChange={(v) => setTimes({ ...times, arrival: v })} /></Field>
              <Field label="وقت المغادرة المتوقع" hint="فارغ = موعد الفرع"><TimeInput clearable label="وقت المغادرة المتوقع" value={times.departure} onChange={(v) => setTimes({ ...times, departure: v })} /></Field>
              <div />
              <Field label="نوع الوحدة" className="sm:col-span-2"><select className="input" aria-invalid={(tried && !f.category_id) || undefined} value={f.category_id} onChange={(e) => setF({ ...f, category_id: e.target.value, room_id: "" })}>{cats.map((c) => <option key={c.id} value={c.id}>{c.name_ar} — {formatCurrency(c.base_price_halalas / 100)} / ليلة — حتى {c.max_capacity} أشخاص</option>)}</select></Field>
              <Field label="الوحدة (اختياري الآن)" hint={rooms.length === 0 && nights > 0 ? "لا توجد وحدة متاحة لكامل الفترة من هذا النوع" : undefined}>
                <select className="input" value={f.room_id} onChange={(e) => setF({ ...f, room_id: e.target.value })}>
                  <option value="">تخصيص لاحقًا</option>
                  {rooms.map((r) => <option key={r.room_id} value={r.room_id}>{r.room_number}{r.block_name ? ` (${r.block_name})` : ""} · {CLEANLINESS_LABELS[r.cleanliness]}</option>)}
                </select>
              </Field>
            </div>
            {/* FRONT-15 / FRONT-08: say why the booking cannot be made yet, instead of a silent disabled button */}
            {nights <= 0 && <p className="mt-2 text-sm text-danger-600" role="alert">المغادرة يجب أن تكون بعد الوصول.</p>}
            {nights > 0 && restrViolations.length > 0 && <RestrictionNotice violations={restrViolations} mode={restrMode} />}
            {nights > 0 && f.check_in < todayISO() && !pastStay && <p className="mt-2 text-sm text-warning-700">تاريخ الوصول قبل اليوم — تأكد من الشهر.</p>}
            {nights > 0 && pastStay && (canLate ? (
              <div className="mt-3 rounded-xl border border-warning-500/30 bg-warning-500/10 p-3" data-testid="late-entry">
                <p className="mb-2 text-sm text-warning-700">مدة هذا الحجز انتهت قبل اليوم. يُقبل إدخالًا متأخرًا بسبب يُسجَّل في سجل الإجراءات (مثل حجز منصة أُدخل بعد المغادرة).</p>
                <Field label="سبب الإدخال المتأخر (إلزامي)"><input className="input" value={lateReason} onChange={(e) => setLateReason(e.target.value)} /></Field>
              </div>
            ) : <p className="mt-2 text-sm text-danger-600" role="alert">مدة هذا الحجز انتهت قبل اليوم؛ يُدخله المشرف أو المدير بسبب. تأكد من التاريخ.</p>)}
            {extraUnits.map((u, i) => (
              <div key={i} className="mt-3 grid items-end gap-3 rounded-xl border border-ink-100 p-3 sm:grid-cols-[1fr_6rem_6rem_auto]">
                <Field label={`الوحدة ${i + 2} — النوع`}><select className="input" value={u.category_id} onChange={(e) => setExtraUnits(extraUnits.map((x, j) => (j === i ? { ...x, category_id: e.target.value } : x)))}>{cats.map((c) => <option key={c.id} value={c.id}>{c.name_ar} — حتى {c.max_capacity}</option>)}</select></Field>
                <Field label="بالغون"><CountSelect label="بالغون" min={1} max={cats.find((c) => c.id === u.category_id)?.max_capacity ?? 1} value={u.adults} onChange={(n) => setExtraUnits(extraUnits.map((x, j) => (j === i ? { ...x, adults: n, companions: Math.min(x.companions, Math.max(0, (cats.find((c) => c.id === u.category_id)?.max_capacity ?? 1) - n)) } : x)))} /></Field>
                <Field label="مرافقون"><CountSelect label="مرافقون" min={0} max={Math.max(0, (cats.find((c) => c.id === u.category_id)?.max_capacity ?? 1) - u.adults)} value={u.companions} onChange={(n) => setExtraUnits(extraUnits.map((x, j) => (j === i ? { ...x, companions: n } : x)))} /></Field>
                <button type="button" onClick={() => setExtraUnits(extraUnits.filter((_, j) => j !== i))} className="btn-ghost mb-0.5 p-2 text-ink-400" aria-label="إزالة الوحدة"><X className="h-4 w-4" /></button>
              </div>
            ))}
            <div className="mt-3 flex flex-wrap items-center gap-3">
              <button type="button" onClick={() => setExtraUnits([...extraUnits, { category_id: f.category_id, adults: 1, companions: 0 }])} className="btn-outline text-xs"><Plus className="h-3.5 w-3.5" /> وحدة أخرى في نفس الحجز</button>
              {extraUnits.length > 0 && <p className="text-[11px] text-ink-400">يُنشأ حجز لكل وحدة بنفس النزيل والتواريخ، دفعة واحدة: إن تعذّر أحدها لا يُنشأ أي منها. تُخصَّص وحدات الحجوزات الإضافية من صفحة كل حجز.</p>}
            </div>
          </Card></div>
          <div hidden={step !== 2} data-testid="step-2"><Card>
            <h2 className="mb-3 font-semibold text-ink-800">النزيل الرئيسي</h2>
            {/* decision 2: a returning guest is picked from the profiles (by name, phone or document); a new one gets a new profile */}
            <div className="mb-3 rounded-xl border border-ink-100 p-3" data-testid="profile-picker">
              {guest ? (
                <div className="flex flex-wrap items-center justify-between gap-2 text-sm">
                  <div className="flex items-center gap-2"><UserCheck className="h-4 w-4 text-success-600" /><span className="font-medium text-ink-800">{guest.full_name}</span><span className="text-xs text-ink-400" dir="ltr">{guest.phone_masked ?? ""}</span>{guest.stays > 0 && <span className="text-xs text-ink-400">· {guest.stays} إقامة سابقة</span>}{guest.rating != null && <Stars n={guest.rating} />}{guest.banned && <span className="inline-flex items-center gap-1 text-xs font-medium text-danger-600"><ShieldBan className="h-3.5 w-3.5" /> محظور: {guest.ban_reason}</span>}</div>
                  <button type="button" onClick={() => { setGuest(null); setF({ ...f, guest_name: "", guest_phone: "", nationality: "" }); }} className="btn-ghost text-xs">تغيير</button>
                </div>
              ) : (
                <div>
                  <div className="relative"><Search className="pointer-events-none absolute right-3 top-1/2 h-4 w-4 -translate-y-1/2 text-ink-400" /><input className="input pr-9" value={profileQ} onChange={(e) => setProfileQ(e.target.value)} placeholder="نزيل سابق؟ ابحث بالاسم أو الجوال أو رقم الوثيقة" aria-label="بحث عن نزيل سابق" /></div>
                  {profileHits.length > 0 && (
                    <ul className="mt-2 divide-y divide-ink-50 rounded-lg border border-ink-100 bg-white text-sm">
                      {profileHits.map((g) => <li key={g.id}><button type="button" onClick={() => { setGuest(g); setNewProfile(false); setProfileQ(""); setProfileHits([]); setF({ ...f, guest_name: g.full_name, nationality: g.nationality ?? f.nationality }); }} className="flex w-full items-center justify-between gap-2 px-3 py-2 text-right hover:bg-ink-50" data-testid="profile-hit"><span>{g.full_name}{g.banned && <span className="mr-2 text-xs text-danger-600">محظور</span>}</span><span className="text-xs text-ink-400" dir="ltr">{g.phone_masked ?? ""} · {g.stays}</span></button></li>)}
                    </ul>
                  )}
                  <label className="mt-2 flex items-center gap-2 text-xs text-ink-500"><input type="checkbox" checked={newProfile} onChange={(e) => setNewProfile(e.target.checked)} /> نزيل جديد (لا تربطه بملف على الجوال نفسه)</label>
                </div>
              )}
            </div>
            <div className="grid gap-3 sm:grid-cols-2">
              <Field label="الاسم (مطلوب)" error={nameShown}><input className="input" value={f.guest_name} aria-invalid={!!nameShown} onChange={(e) => setF({ ...f, guest_name: e.target.value })} /></Field>
              <Field label={guest ? "الجوال" : "الجوال (مطلوب)"} error={phoneShown} hint={guest ? "يبقى جوال الملف المختار إن تُرك فارغًا" : "يُعاد استخدام ملف النزيل بالجوال نفسه ما لم تُعلّم «نزيل جديد»"}><input className="input" dir="ltr" inputMode="tel" autoComplete="tel" value={f.guest_phone} aria-invalid={!!phoneShown} onChange={(e) => setF({ ...f, guest_phone: e.target.value })} placeholder="05xxxxxxxx" /></Field>
              <Field label="الجنسية"><NationalityField value={f.nationality} onChange={(v) => setF({ ...f, nationality: v })} /></Field>
              <div className="grid grid-cols-2 gap-3">
                <Field label="بالغون"><CountSelect label="بالغون" min={1} max={maxCap} value={f.adults} invalid={!capacityOk} onChange={(n) => setF({ ...f, adults: n, companions: Math.min(f.companions, Math.max(0, maxCap - n)) })} /></Field>
                <Field label="مرافقون"><CountSelect label="مرافقون" min={0} max={Math.max(0, maxCap - f.adults)} value={f.companions} onChange={(n) => setF({ ...f, companions: n })} /></Field>
              </div>
              {!capacityOk && <p className="text-xs text-danger-600 sm:col-span-2">عدد النزلاء يتجاوز سعة نوع الوحدة.</p>}
              <div className="space-y-2 sm:col-span-2">
                {companionRows.map((c, i) => (
                  <div key={i} className="grid grid-cols-[1fr_9rem_auto] items-center gap-2">
                    <input className="input" placeholder={`اسم المرافق ${i + 1}`} value={c.full_name} aria-invalid={!!companionErr[i]} aria-label={`اسم المرافق ${i + 1}`} onChange={(e) => setCompanionRows(companionRows.map((x, j) => (j === i ? { ...x, full_name: e.target.value } : x)))} />
                    <input className="input" placeholder="صلة القرابة" value={c.relationship} onChange={(e) => setCompanionRows(companionRows.map((x, j) => (j === i ? { ...x, relationship: e.target.value } : x)))} />
                    <button type="button" onClick={() => setCompanionRows(companionRows.filter((_, j) => j !== i))} className="btn-ghost p-2 text-ink-400" aria-label="إزالة المرافق"><X className="h-4 w-4" /></button>
                    {companionErr[i] && <p className="col-span-3 text-xs text-danger-600" role="alert">{companionErr[i]}</p>}
                  </div>
                ))}
                <button type="button" onClick={() => setCompanionRows([...companionRows, { full_name: "", relationship: "" }])} className="btn-ghost text-xs text-brand-700"><Users className="h-3.5 w-3.5" /> تسجيل اسم مرافق (اختياري)</button>
                {companionRows.length > 0 && <p className="text-[11px] text-ink-400">يُسجَّل كل مرافق كنزيل في الحجز وتبقى مطابقة هويته عند الوصول.</p>}
              </div>
            </div>
          </Card></div>
          <div hidden={step !== 3} data-testid="step-3"><Card>
            <h2 className="mb-3 font-semibold text-ink-800">المصدر والتفاصيل</h2>
            <div className="grid gap-3 sm:grid-cols-2">
              <Field label="مصدر الحجز"><select className="input" value={f.source_id} onChange={(e) => setF({ ...f, source_id: e.target.value })}>{sources.map((s) => <option key={s.id} value={s.id}>{s.name}</option>)}</select></Field>
              <Field label={`رقم الحجز في المنصة${source?.external_reference_required ? " (مطلوب)" : ""}`} hint={extraUnits.length > 0 && f.external_ref ? "رقم واحد للمجموعة كلها؛ لا يُقبل في حجز أو مجموعة أخرى" : undefined}><input className="input" dir="ltr" value={f.external_ref} onChange={(e) => setF({ ...f, external_ref: e.target.value })} aria-label="رقم الحجز في المنصة" /></Field>
              {source?.kind === "external" && <>
                <Field label="من يقبض المبلغ (مطلوب)" hint="إن قبضت المنصة يُسجَّل سند «آجل عبر المنصات» تلقائيًا ويُطابَق لاحقًا مع إيداعها">
                  <select className="input" value={f.platform_collects == null ? "" : f.platform_collects ? "platform" : "property"} onChange={(e) => setF({ ...f, platform_collects: e.target.value === "" ? null : e.target.value === "platform" })} aria-label="من يقبض المبلغ" data-testid="platform-collects">
                    <option value="">— اختر —</option><option value="platform">المنصة قبضت المبلغ</option><option value="property">المنشأة تقبض عند الوصول</option>
                  </select>
                </Field>
                <Field label="تاريخ الحجز في المنصة" hint="يُحسب منه تقرير الحجوزات المتأخرة الإدخال"><input type="date" className="input" dir="ltr" max={todayISO()} value={f.platform_booked_on} onChange={(e) => setF({ ...f, platform_booked_on: e.target.value })} aria-label="تاريخ الحجز في المنصة" /></Field>
              </>}
              <Field label="نوع الحجز"><select className="input" value={f.booking_type} onChange={(e) => setF({ ...f, booking_type: e.target.value })}><option value="individual">فرد</option><option value="company">شركة</option></select></Field>
              {f.booking_type === "company" && <Field label="اسم الشركة"><input className="input" value={f.company_name} onChange={(e) => setF({ ...f, company_name: e.target.value })} /></Field>}
              {companyTaxVisible && <Field label="الرقم الضريبي (اختياري)" hint="15 رقمًا يبدأ وينتهي بـ 3" error={vatErr}><input className="input" dir="ltr" inputMode="numeric" value={f.company_vat ?? ""} data-testid="new-company-vat" onChange={(e) => setF({ ...f, company_vat: e.target.value })} /></Field>}
              {companyTaxVisible && <Field label="صندوق البريد (اختياري)" error={poBoxErr}><input className="input" dir="ltr" inputMode="numeric" value={f.company_po_box ?? ""} data-testid="new-company-po-box" onChange={(e) => setF({ ...f, company_po_box: e.target.value })} /></Field>}
              <Field label="الغرض"><select className="input" value={f.visit_purpose} onChange={(e) => setF({ ...f, visit_purpose: e.target.value })}><option value="">—</option>{["سياحة", "زيارة أقارب", "عمل", "ديني", "رياضة وترفيه", "أخرى"].map((x) => <option key={x} value={x}>{x}</option>)}</select></Field>
              <Field label="ملاحظات" className="sm:col-span-2"><textarea className="input" rows={2} value={f.notes} onChange={(e) => setF({ ...f, notes: e.target.value })} /></Field>
            </div>
          </Card></div>
          <WizardNav step={step} setStep={setStep} canNext={step === 1 ? step1Ok : step === 2 ? step2Ok : false} onBlocked={showMissing} reason={step === 1 && !step1Ok ? "حدّد مدة صحيحة ونوع الوحدة، وسبب الإدخال المتأخر إن لزم." : step === 2 && !step2Ok ? blockReason : null} />
        </div>
        <div className="space-y-4" hidden={step !== 3}>
          <Card>
            <h2 className="mb-3 flex items-center gap-2 font-semibold text-ink-800"><Calculator className="h-4 w-4 text-brand-600" /> التسعير</h2>
            <div className="space-y-3">
              <Toggle checked={f.override} onChange={(v) => setF({ ...f, override: v, nightly_rate: v ? (quote?.nightly_rate ?? cat?.base_price_halalas ?? 0) : null })} label="سعر ليلة يدوي لكل الليالي" />
              {f.override && <><MoneyInput valueHalalas={f.nightly_rate} onChange={(h) => setF({ ...f, nightly_rate: h })} />{!isMgr && <p className="text-[11px] text-ink-400">لا يقل عن السعر المحسوب؛ الأقل خصمٌ ضمن حدك.</p>}</>}
              {canDiscount && <>
                <Field label="خصم (إجمالي)" error={!quote && quoteError && f.discount > 0 ? quoteError : null} hint={quote?.discount_max != null ? (isMgr ? undefined : `المسموح لك حتى ${formatCurrency(quote.discount_max / 100)}${quote.supervisor_max_discount_bp ? ` (حتى ${quote.supervisor_max_discount_bp / 100}% وبما لا ينزل تحت أدنى سعر)` : " — لا خصم للمشرف في هذا الفرع"}`) : undefined}>
                  <MoneyInput valueHalalas={f.discount} onChange={(h) => setF({ ...f, discount: h ?? 0 })} />
                </Field>
                {f.discount > 0 && <Field label="سبب الخصم (إلزامي)" error={reasonTried && !f.discount_reason.trim() ? "اكتب سبب الخصم." : null}><input id="discount-reason" className="input" value={f.discount_reason} aria-invalid={(reasonTried && !f.discount_reason.trim()) || undefined} onChange={(e) => setF({ ...f, discount_reason: e.target.value })} aria-label="سبب الخصم" /></Field>}
              </>}
            </div>
            {quote && (
              <div className="mt-4 space-y-1.5 rounded-xl bg-ink-50 p-3 text-sm">
                {quote.runs && quote.runs.length > 0 ? <RunList runs={quote.runs} basis={quote.basis} channel={quote.channel} /> : <Row l={`الإيجار (${quote.nights} × ${formatCurrency(quote.nightly_rate / 100)})`} v={formatCurrency(quote.rent / 100)} />}
                {quote.runs && quote.runs.length > 0 && <Row l={`الإيجار (${quote.nights} ${quote.nights === 1 ? "ليلة" : "ليالٍ"})`} v={formatCurrency(quote.rent / 100)} />}
                {quote.discount !== 0 && <Row l="الخصم" v={formatCurrency(quote.discount / 100)} />}
                {quote.tax_rate_bp > 0 && <Row l={`الضريبة ${quote.tax_rate_bp / 100}% ${quote.prices_include_tax ? "(مضمنة)" : ""}`} v={formatCurrency(quote.tax / 100)} />}
                <div className="border-t border-ink-200 pt-1.5"><Row l="الإجمالي" v={formatCurrency(quote.total / 100)} strong /></div>
              </div>
            )}
          </Card>
          <Card>
            <Toggle checked={f.confirm} onChange={(v) => setF({ ...f, confirm: v })} label="تأكيد الحجز مباشرة" />
            <p className="mt-1 text-xs text-ink-400">بدون تأكيد يبقى الحجز «بانتظار التحقق» ولا يحجز الوحدة إلا بعد تخصيصها.</p>
            {similarFailed && similar.length === 0 && (
              <p className="mt-3 rounded-lg border border-rai-line bg-rai-warning-tint p-3 text-xs text-rai-ink" role="status" data-testid="similar-booking-failed">
                تعذّر التحقق من وجود حجز مشابه الآن. لم يُمنع الحفظ، لكن تأكد يدويًا أنه ليس حجزًا مكررًا.
              </p>
            )}
            {similar.length > 0 && (
              <div className="mt-3 rounded-lg border border-rai-line bg-rai-warning-tint p-3 text-sm text-rai-ink" role="status" data-testid="similar-booking-warning">
                <p className="font-semibold">{similar.some((x) => x.same_phone) ? "يبدو أن هذا الحجز مكرر" : "يوجد حجز بنفس الاسم"}</p>
                <p className="mt-1 text-xs" data-testid="similar-booking-text">
                  {similar.some((x) => x.same_phone)
                    ? "يوجد حجز بنفس نوع الوحدة وفي نفس التواريخ لنفس رقم الجوال "
                    : "يوجد حجز بنفس نوع الوحدة وفي نفس التواريخ باسم مطابق لكن برقم جوال مختلف، فقد يكون نزيلًا آخر "}
                  (<bdi dir="ltr" className="whitespace-nowrap">{(similar.some((x) => x.same_phone) ? similar.filter((x) => x.same_phone) : similar).map((x) => x.internal_ref).join(" , ")}</bdi>).
                  {" "}تأكد أنه حجز مختلف قبل الحفظ؛ يمكنك المتابعة إن كان كذلك.
                </p>
              </div>
            )}
            {restrViolations.length > 0 && <RestrictionNotice violations={restrViolations} mode={restrMode} />}
            <button type="submit" disabled={busy || !!blockReason} aria-describedby={blockReason ? "create-block-reason" : undefined} title={blockReason ?? undefined} className="btn-primary mt-4 w-full" data-testid="create-reservation">{busy ? <Spinner className="h-4 w-4" /> : <CalendarPlus className="h-4 w-4" />} {extraUnits.length > 0 ? `إنشاء ${extraUnits.length + 1} حجوزات` : "إنشاء الحجز"}</button>
            {blockReason && !busy && <p id="create-block-reason" className="mt-2 text-xs text-ink-600" role="status" data-testid="create-block-reason">لا يمكن الإنشاء الآن: {blockReason}</p>}
            {restrBlocked && restrCanOverride && (
              <div className="mt-3 rounded-xl border border-rai-danger p-3" data-testid="restriction-override">
                <Field label="سبب تجاوز القيد (إلزامي، يُسجَّل في سجل الإجراءات)" error={ovTried && ovReason.trim().length < 3 ? "اكتب سببًا من 3 أحرف على الأقل." : null}>
                  <input className="input" value={ovReason} maxLength={500} aria-invalid={(ovTried && ovReason.trim().length < 3) || undefined} onChange={(e) => setOvReason(e.target.value)} data-testid="restriction-override-reason" />
                </Field>
                <button type="button" disabled={busy || ovReason.trim().length < 3} onClick={() => { setOvTried(true); if (ovReason.trim().length >= 3) void submit(ovReason.trim()); }} className="btn-outline mt-2 w-full border-rai-danger text-rai-danger" data-testid="create-reservation-override">إنشاء الحجز مع تجاوز القيد</button>
              </div>
            )}
          </Card>
        </div>
      </form>
    </div>
  );
}
/** A bounded count as a drop-down: only values the unit can hold are offered (owner request, 25 Nov), never an arbitrary number. */
function CountSelect({ value, min, max, onChange, label, invalid, id }: { value: number; min: number; max: number; onChange: (n: number) => void; label: string; invalid?: boolean; id?: string }) {
  const top = Math.max(min, max);
  return (
    <select id={id} className="input" aria-label={label} aria-invalid={invalid || undefined} value={Math.min(Math.max(value, min), top)} onChange={(e) => onChange(Number(e.target.value))}>
      {Array.from({ length: top - min + 1 }, (_, i) => min + i).map((n) => <option key={n} value={n}>{n}</option>)}
    </select>
  );
}
const STEPS = ["المدة والوحدة", "النزيل", "المصدر والسعر"];
/** 0158: the Arabic line of one violated rule, naming the rule and its night */
function restrLineAr(v: StayRestrictionViolation): string {
  const d = `${v.night.slice(8, 10)}/${v.night.slice(5, 7)}/${v.night.slice(0, 4)}`;
  if (v.rule === "min_stay") return `الوصول في ${d}: أقل مدة إقامة ${v.min_stay === 2 ? "ليلتان" : `${v.min_stay ?? ""} ليالٍ`} والمدة المختارة أقصر.`;
  if (v.rule === "closed_to_arrival") return `الوصول في ${d} مغلق لهذا النوع.`;
  return `ليلة ${d} عليها إيقاف بيع لهذا النوع.`;
}
/** 0158: red block on a direct source; amber «recorded with a review item» on a booking the staff entered as a platform booking (user decisions 2026-11-28) */
function RestrictionNotice({ violations, mode }: { violations: StayRestrictionViolation[]; mode: "block" | "record_and_review" }) {
  const review = mode === "record_and_review";
  return (
    <div className={`mt-3 rounded-xl border p-3 text-sm ${review ? "border-rai-warning bg-rai-warning-tint text-rai-warning" : "border-rai-danger bg-rai-danger-tint text-rai-danger"}`} role="alert" data-testid={review ? "restriction-review-note" : "restriction-block"}>
      <p className="font-semibold">{review ? "التواريخ تخالف قيد إقامة — سيُسجَّل الحجز مع تنبيه مراجعة" : "لا يمكن الحجز في هذه التواريخ"}</p>
      <ul className="mt-1 list-inside list-disc space-y-0.5 text-xs" data-testid="restriction-lines">{violations.map((v, i) => <li key={`${v.rule}-${v.night}-${i}`} dir="rtl">{restrLineAr(v)}</li>)}</ul>
      <p className="mt-1 text-xs">{review
        ? "يُسجَّل الحجز لأنه أُدخل كحجز منصة برقمها، ويُضاف تنبيه مراجعة يراه المالك. هذا إثبات لما أدخله الموظف عن الحجز في المنصة، وليس تأكيدًا من المنصة نفسها."
        : "غيّر التواريخ أو نوع الوحدة. للمالك أو المدير تجاوز القيد بسبب يُسجَّل، من خطوة المصدر والسعر."}</p>
    </div>
  );
}
function WizardNav({ step, setStep, canNext, reason, onBlocked }: { step: 1 | 2 | 3; setStep: (n: 1 | 2 | 3) => void; canNext: boolean; reason: string | null; onBlocked: () => void }) {
  return (
    <div><div className="flex justify-between gap-2" data-testid="wizard-nav">
      {step > 1 ? <button type="button" className="btn-ghost" onClick={() => setStep((step - 1) as 1 | 2)}>السابق</button> : <span />}
      {step < 3 && <button type="button" className="btn-primary wizard-next" data-blocked={!canNext || undefined} aria-describedby={reason ? "wizard-step-block-reason" : undefined} onClick={() => (canNext ? setStep((step + 1) as 2 | 3) : onBlocked())}>التالي</button>}
    </div>{reason && <p id="wizard-step-block-reason" data-testid="wizard-step-block-reason" role="status" className="mt-2 text-xs text-ink-600">{reason}</p>}</div>
  );
}
const BASIS_AR: Record<PriceRun["basis"], string> = { base: "أساسي", calendar: "التقويم", platform: "سعر المنصات", weekly: "أسبوعي", monthly: "شهري", manual: "يدوي", kept: "بنفس السعر", legacy: "سابق" };
/** The stay night by night, grouped by price (0030): 3 ليالٍ × 250 · التقويم */
function RunList({ runs, basis, channel }: { runs: PriceRun[]; basis?: string; channel?: string }) {
  const shown = runs.slice(0, 6);
  return (
    <div className="space-y-0.5 border-b border-ink-200 pb-1.5 text-xs text-ink-500" data-testid="quote-runs">
      {basis === "weekly" && <p className="font-medium text-brand-700">بالسعر الأسبوعي للنوع</p>}
      {basis === "monthly" && <p className="font-medium text-brand-700">بالسعر الشهري للنوع</p>}
      {channel === "platform" && basis === "daily" && <p className="font-medium text-brand-700">حجز منصة: سعر المنصات حيث وُجد</p>}
      {shown.map((r) => (
        <div key={r.from} className="flex justify-between gap-2">
          <span><span dir="ltr">{r.from.slice(8, 10)}/{r.from.slice(5, 7)}</span> · {r.nights} {r.nights === 1 ? "ليلة" : "ليالٍ"} × {formatCurrency(r.price / 100)}</span>
          <span className="text-ink-400">{BASIS_AR[r.basis]}</span>
        </div>
      ))}
      {runs.length > shown.length && <p className="text-ink-400">و{runs.length - shown.length} فترات أخرى</p>}
    </div>
  );
}
function Row({ l, v, strong }: { l: string; v: string; strong?: boolean }) { return <div className={`flex justify-between ${strong ? "font-semibold text-ink-800" : "text-ink-600"}`}><span>{l}</span><span dir="ltr">{v}</span></div>; }
