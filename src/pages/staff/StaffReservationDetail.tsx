import { deleteSignalScope } from "../../lib/operatorEntry";
import { OperatorGuestReveal } from "../../components/OperatorGuestReveal";
import { useEffect, useState, useCallback } from "react";
import { auditActionLabel } from "../../lib/auditLabels";
import { useParams, useNavigate, useLocation, Link } from "react-router-dom";
import { ArrowLeft, UserCheck, UserX, CreditCard, CheckCircle2, XCircle, Sparkles, DoorClosed, IdCard, Printer, UserPlus } from "lucide-react";
import { supabase } from "../../lib/supabase";
import { useAuth } from "../../lib/auth";
import { staffApi, toArabicError } from "../../lib/api";
import { Card, Spinner, EmptyState, ErrorBanner, Badge } from "../../components/ui";
import { Notice } from "../../components/roomai";
import {
  RESERVATION_STATUS_LABELS, PAYMENT_STATUS_LABELS, GUEST_VERIFICATION_LABELS, RELATIONSHIP_LABELS, IDENTITY_TYPE_LABELS, ROOM_STATUS_LABELS,
  type ReservationStatus, type PaymentStatus, type GuestVerificationStatus, type AccessStatus, type IdentityType, type RoomStatus,
} from "../../lib/types";
import { formatCurrency, maskId, formatDateTime, todayISO, COUNT } from "../../lib/utils";
import { Modal, Field, ActionForm, Submit, ReasonInput } from "../../components/forms";
import { latinDigits, registrationTarget } from "../../lib/validation";
import { canReadGuestRows } from "../../lib/guestReadAccess";
import { stageFinished, guestsKnown } from "../../lib/stageFinished";
import { ReservationOperations } from "../../components/ReservationOperations";
import { StayProgress, stagesDone, nextStep, type StaySection } from "../../components/StayProgress";
import { StayCycle } from "../../components/StayCycle";
import { GuestAlerts, OfficeGuestDialog, PlatformPanel, GroupPanel, StaySummaryDialog, GuestEntryBadge } from "../../components/Guests";
import { opsApi, type ReservationDetail, type GroupSummary } from "../../lib/api";

interface Detail {
  id: string; internal_ref: string; external_ref: string | null; status: ReservationStatus;
  branch_id: string; room_id: string | null; room_category_id: string | null;
  check_in: string; check_out: string; adults: number; companions: number;
  expected_arrival_time: string | null; expected_departure_time: string | null; group_ref: string | null;
  rent_amount_halalas: number; total_halalas: number; paid_halalas: number;
  payment_status: PaymentStatus; identity_status: GuestVerificationStatus;
  government_registration: boolean; shomoos_accepted_at?: string | null; children_ages?: number[] | null; gov_registration_ref: string | null; access_status: AccessStatus; keybox_delivered: boolean;
  security_hold: boolean; security_hold_reason: string | null;
  checkin_approved_by: string | null; checkin_approved_at: string | null; actual_check_in: string | null; actual_check_out: string | null;
  notes: string | null;
  source?: { name: string } | null;
  room?: { room_number: string; status: RoomStatus } | null;
  room_category?: { name_ar: string } | null;
  branch?: { name_ar: string } | null;
}

interface GuestDetail {
  id: string; is_primary: boolean; full_name: string; identity_type: IdentityType | null;
  identity_number_last4: string | null; nationality: string | null; birth_date: string | null;
  phone: string | null; relationship: string | null; verification_status: GuestVerificationStatus; data_submitted: boolean;
}

interface RoomOption { id: string; room_number: string; status: RoomStatus }

const RESERVATION_SELECT = `
  id, internal_ref, external_ref, status, branch_id, room_id, room_category_id,
  check_in, check_out, adults, companions,
  identity_status, expected_arrival_time, expected_departure_time, group_ref,
  government_registration, shomoos_accepted_at, children_ages, access_status, keybox_delivered,
  security_hold, security_hold_reason,
  checkin_approved_by, checkin_approved_at, actual_check_in, actual_check_out, notes,
  source:booking_sources(name), room:rooms(room_number, status), room_category:room_categories(name_ar), branch:branches(name_ar)
`;

export default function StaffReservationDetail() {
  // set by the new-booking wizard when the booking was made but the company VAT number / P.O. box could not be saved on every unit
  const companyTaxNotice = (useLocation().state as { companyTaxNotice?: string } | null)?.companyTaxNotice ?? null;
  const { id } = useParams();
  const navigate = useNavigate();
  const { profile, can, permissions } = useAuth();
  const role = profile?.role;
  // money is shown to whoever the permissions matrix gives money (the server strips it in fn_reservation_detail too)
  const canMoney = permissions.seesMoney;

  const [detail, setDetail] = useState<Detail | null>(null);
  const [stageOpen, setStageOpen] = useState<Record<string, boolean>>({});   // the user's own choice per stage group; absent = the default below
  const [guests, setGuests] = useState<GuestDetail[]>([]);
  /** bumps on every load, so the stay cycle and the ledger refresh with the page */
  const [tick, setTick] = useState(0);
  // bumped when a part of the page OTHER than the stay card changes the stay: the card's last message is then out of date
  const [elsewhere, setElsewhere] = useState(0);
  const [loading, setLoading] = useState(true);
  const [loadError, setLoadError] = useState<string | null>(null);
  const [action, setAction] = useState<string | null>(null);
  const [actionError, setActionError] = useState<string | null>(null);

  // Inline forms
  const [rejectingGuest, setRejectingGuest] = useState<string | null>(null);
  const [rejectReason, setRejectReason] = useState("");
  const [rooms, setRooms] = useState<RoomOption[]>([]);
  const [group, setGroup] = useState<GroupSummary | null>(null);
  const [selectedRoom, setSelectedRoom] = useState("");
  // phase 5 (0038): bans, the hold, the rating, the platform's fields and the acknowledgements come from fn_reservation_detail
  const [extra, setExtra] = useState<ReservationDetail | null>(null);
  const [officeGuest, setOfficeGuest] = useState<{ open: boolean; guest: GuestDetail | null }>({ open: false, guest: null });
  const [summaryOpen, setSummaryOpen] = useState(false);
  const canOffice = can("guest.enter");
  const canApproveId = can("identity.approve");   // the server refuses anyone else: the buttons are not shown to them

  const load = useCallback(async () => {
    if (!id) return;
    try {
      const [res, g] = await Promise.all([
        supabase.from("reservations").select(RESERVATION_SELECT).eq("id", id).maybeSingle(),
        supabase.from("reservation_guests").select("id, is_primary, full_name, identity_type, nationality, relationship, verification_status, data_submitted").eq("reservation_id", id).order("is_primary", { ascending: false }),
      ]);
      if (res.error) throw res.error;
      if (g.error) throw g.error;
      // money columns are not selectable through the table (0009 column gate): they come from the role-gated ledger RPC
      let d = res.data as unknown as Detail | null;
      if (d) {
        const fin = canMoney ? await supabase.rpc("fn_reservation_finance", { p_reservation: id }) : { data: null };
        const f = (fin.data ?? null) as { total?: number; net_collected?: number; rent?: number } | null;
        d = { ...d, total_halalas: f?.total ?? 0, paid_halalas: f?.net_collected ?? 0, rent_amount_halalas: f?.rent ?? 0 };
      }
      // 0144: the phone, birth date, document tail and the government reference are no longer selectable through the tables;
      // they arrive from the role-masked fn_reservation_detail (owner/manager/supervisor only for phone and birth date)
      let ex: ReservationDetail | null = null;
      if (canMoney) { try { ex = await opsApi.detail(id); } catch { ex = null; } }
      // 0146 (code first): the payment status also comes from the role-masked detail now, not from the table column
      if (d) d = { ...d, gov_registration_ref: (ex?.reservation?.gov_registration_ref as string | null | undefined) ?? null, payment_status: ((ex?.reservation?.payment_status as PaymentStatus | undefined) ?? "pending") as PaymentStatus };
      setDetail(d);
      setGuests(((g.data as unknown as Array<Omit<GuestDetail, "identity_number_last4" | "birth_date" | "phone">>) ?? []).map((x) => {
        const e = ex?.guests?.find((y) => y.id === x.id);
        return { ...x, identity_number_last4: e?.identity_number_last4 ?? null, birth_date: ((e as { birth_date?: string | null } | undefined)?.birth_date) ?? null, phone: e?.phone ?? null };
      }));
      setExtra(ex);
      setTick((t) => t + 1);
      setLoadError(null);
    } catch (e) {
      setLoadError(toArabicError(e));
    } finally {
      setLoading(false);
    }
  }, [id, canMoney]);

  useEffect(() => { load(); }, [load]);
  useEffect(() => {
    if (!id || !detail?.group_ref) { setGroup(null); return; }
    opsApi.groupSummary(id).then(setGroup).catch(() => setGroup(null));
  }, [id, detail?.group_ref, tick]); // eslint-disable-line react-hooks/exhaustive-deps

  // Realtime
  useEffect(() => {
    if (!id) return;
    const ch = supabase.channel(`res-${id}`).on("postgres_changes", { event: "*", schema: "public", table: "reservations", filter: `id=eq.${id}` }, () => load()).on("postgres_changes",{event:"INSERT",schema:"public",table:"realtime_deletes",...deleteSignalScope("reservations")},()=>load()).subscribe();
    return () => { supabase.removeChannel(ch); };
  }, [id, load]);

  // Rooms available for assignment (same branch + category)
  useEffect(() => {
    if (!detail || detail.room_id || !detail.room_category_id) { setRooms([]); return; }
    let alive = true;
    (async () => {
      try {
        const data = await opsApi.availableRooms(detail.branch_id, detail.check_in, detail.check_out, detail.room_category_id, detail.id);
        if (alive) setRooms(data.map((r) => ({ id: r.room_id, room_number: r.room_number, status: r.status as RoomStatus })));
      } catch { if (alive) setRooms([]); }
    })();
    return () => { alive = false; };
  }, [detail?.id, detail?.room_id, detail?.room_category_id, detail?.branch_id, detail?.check_in, detail?.check_out]); // eslint-disable-line react-hooks/exhaustive-deps

  async function run(name: string, fn: () => Promise<void>) {
    setAction(name); setActionError(null);
    try {
      await fn();
      await load();
    } catch (e) {
      setActionError(toArabicError(e));
    } finally {
      setAction(null);
    }
  }

  // ---- Identity ----
  const approveIdentity = (guestId: string) => run("identity_" + guestId, async () => { await staffApi.approveIdentity(guestId, true); });
  const rejectIdentity = (guestId: string) => run("reject_" + guestId, async () => {
    if (!rejectReason.trim()) throw new Error("REASON_REQUIRED");
    await staffApi.approveIdentity(guestId, false, rejectReason.trim());
    setRejectingGuest(null); setRejectReason("");
  });

  // ---- Room assignment ----
  const assignRoom = () => run("assign", async () => {
    if (!id) return;
    if (!selectedRoom) throw new Error("ROOM_NOT_FOUND");
    await staffApi.assignRoom(id, selectedRoom);
    setSelectedRoom("");
  });

  if (loading) return <div className="flex justify-center py-12"><Spinner className="h-8 w-8" /></div>;
  if (loadError && !detail) return <ErrorBanner message={loadError} />;
  if (!detail) return <EmptyState title="الحجز غير موجود" />;

  const remaining = Math.max(0, detail.total_halalas - detail.paid_halalas);
  // U3: the next-step button moves to the section that does it (each keeps its own rules)
  const prog = { status: detail.status, identity_status: detail.identity_status, has_room: !!detail.room, total_halalas: detail.total_halalas, paid_halalas: detail.paid_halalas, check_out: detail.check_out, today: todayISO(),
    government_registration: !!detail.government_registration, shomoos_accepted_at: detail.shomoos_accepted_at ?? null, access_status: detail.access_status };
  // a finished stage folds, an unfinished one stays open, and the group that holds the next step is always open (a person's own toggle wins)
  const doneN = stagesDone(prog), next = nextStep(prog);
  const groupOf = (sec: StaySection) => (sec === "guests" ? "identity" : sec === "room" ? "payment" : "stay");
  // «finished» is read from the same states the sections show and the lists use, never from the strip alone: the identity stage needs the booking verified AND every
  // registered guest verified with data in AND no counted guest still missing; the money stage needs a unit and nothing owing by the lists' own predicate (isPaymentOpen)
  const ended = ["cancelled", "rejected", "closed", "checked_out", "no_show"].includes(detail.status);
  // an unreadable guest list (RLS, 0113) arrives as an empty list: rows, or the effective read access (the policy's own predicate), count as evidence about the guests
  const guestsReadable = guestsKnown(guests.length, canReadGuestRows(role, permissions.pageAccess));
  const missingGuests = ended || !guestsReadable ? 0 : Math.max(0, registrationTarget(detail) - guests.length);
  const finished: Record<string, boolean> = stageFinished({ status: detail.status, identity_status: detail.identity_status, payment_status: detail.payment_status, has_room: !!detail.room, canMoney, guestsReadable, doneN, missingGuests, guests });
  const isOpen = (g: "identity" | "payment" | "stay") => stageOpen[g] ?? (!finished[g] || (!!next && groupOf(next.section) === g));
  const toggle = (g: "identity" | "payment" | "stay") => setStageOpen((m) => ({ ...m, [g]: !isOpen(g) }));
  const jump = (sec: StaySection) => {
    const g = groupOf(sec);
    if (!isOpen(g)) setStageOpen((m) => ({ ...m, [g]: true }));
    window.setTimeout(() => document.getElementById(`res-${sec}`)?.scrollIntoView({ behavior: "smooth", block: "start" }), 0);
  };

  return (
    <div>
      {/* FRONT-18: back to where the user came from (the board, the arrivals…), a full touch target */}
      <button onClick={() => (window.history.state?.idx > 0 ? navigate(-1) : navigate("/staff/reservations"))} className="mb-4 inline-flex min-h-[44px] items-center gap-1.5 text-sm text-ink-500 hover:text-ink-700">
        <ArrowLeft className="h-4 w-4" /> رجوع
      </button>

      <div className="mb-6 flex flex-wrap items-start justify-between gap-3">
        <div>
          <h1 className="text-xl font-bold text-ink-800">{detail.internal_ref}</h1>
          <p className="mt-1 text-sm text-ink-500">
            {detail.branch?.name_ar} · {detail.room?.room_number ?? "—"} · {detail.room_category?.name_ar}
          </p>
          <p className="mt-1 text-xs text-ink-400">
            من <bdi>{detail.check_in}{detail.expected_arrival_time ? ` ${detail.expected_arrival_time.slice(0, 5)}` : ""}</bdi> إلى <bdi>{detail.check_out}{detail.expected_departure_time ? ` ${detail.expected_departure_time.slice(0, 5)}` : ""}</bdi> · {detail.source?.name}
          </p>
        </div>
        <div className="flex flex-wrap gap-2">
          <Badge className="bg-brand-50 text-brand-700">{RESERVATION_STATUS_LABELS[detail.status]}</Badge>
          {canMoney && <Badge className="bg-warning-500/10 text-warning-700">{PAYMENT_STATUS_LABELS[detail.payment_status]}</Badge>}
          <Badge className={detail.identity_status === "verified" ? "bg-success-500/10 text-success-600" : "bg-ink-100 text-ink-500"}>{GUEST_VERIFICATION_LABELS[detail.identity_status]}</Badge>
        </div>
      </div>
      {group && group.units.length > 1 && (
        <div className="mb-4 flex flex-wrap items-center gap-2 rounded-xl border border-brand-100 bg-brand-50/50 px-3 py-2 text-xs text-ink-600">
          <span className="font-medium text-brand-700">حجز جماعي {detail.group_ref} — {group.units.length} وحدات:</span>
          {group.units.map((g) => g.id === detail.id
            ? <span key={g.id} className="rounded-md bg-white px-2 py-0.5 font-mono font-semibold text-ink-800 shadow-sm">{g.internal_ref}{g.room_number ? ` · ${g.room_number}` : ""}</span>
            : <Link key={g.id} to={`/staff/reservations/${g.id}`} className="rounded-md px-2 py-0.5 font-mono hover:bg-white">{g.internal_ref}{g.room_number ? ` · ${g.room_number}` : ` · ${g.category_name ?? ""}`}</Link>)}
        </div>
      )}

      {/* decision 21: the ban's red alert, the hold and the rating; the hold is also shown to roles without the detail RPC */}
      {extra ? <GuestAlerts d={extra} onChanged={load} part="alerts" /> : detail.security_hold && (
        <div className="mb-4 rounded-xl border border-danger-500/30 bg-danger-500/10 px-4 py-3 text-sm text-danger-600">
          <p className="font-semibold">يوجد حظر على هذا الحجز</p>
          {detail.security_hold_reason && <p className="mt-0.5 text-xs">{detail.security_hold_reason}</p>}
        </div>
      )}

      <StayProgress canMoney={canMoney} onJump={jump} r={{ ...prog, identity_incomplete: !ended && guestsReadable && doneN >= 2 && !finished.identity, identity_unknown: !ended && !guestsReadable && doneN >= 2 }} />
      {extra && <GuestAlerts d={extra} onChanged={load} part="info" />}

      {loadError && <div className="mb-4"><ErrorBanner message={loadError} /></div>}
      {companyTaxNotice && <div className="mb-4"><Notice kind="warning" testId="company-tax-save-failed">{companyTaxNotice}</Notice></div>}
      {actionError && <div className="mb-4"><ErrorBanner message={actionError} /></div>}
      <div className="grid grid-cols-[minmax(0,1fr)] gap-4 lg:grid-cols-2">
        <StageHeading k="identity" label="الحجز والهوية" hint={guestsReadable ? "النزلاء ومطابقة الهوية" : "مطابقة الهوية، وبيانات النزلاء لأصحاب الصلاحية"} open={isOpen("identity")} done={finished.identity} onToggle={() => toggle("identity")} />
        <div className={isOpen("identity") ? "contents" : "hidden"} data-testid="res-group-identity">
        {/* Guests / Identity */}
        <Card id="res-guests" className="scroll-mt-20">
          <div className="mb-3 flex flex-wrap items-center justify-between gap-2">
            <div className="flex items-center gap-2"><UserCheck className="h-5 w-5 text-brand-600" /><h2 className="text-base font-semibold text-ink-800">النزلاء ومطابقة الهوية</h2></div>
            <div className="flex flex-wrap gap-2">
              {canMoney && <button onClick={() => setSummaryOpen(true)} className="btn-outline text-xs" data-testid="stay-summary-btn"><Printer className="h-3.5 w-3.5" /> ملخص الإقامة</button>}
              {canOffice && guests.length < registrationTarget(detail) && !["cancelled", "rejected", "closed", "checked_out", "no_show"].includes(detail.status) && <button onClick={() => setOfficeGuest({ open: true, guest: null })} className="btn-outline text-xs" data-testid="office-add-guest"><UserPlus className="h-3.5 w-3.5" /> إضافة نزيل من الوثيقة</button>}
            </div>
          </div>
          <div className="space-y-3">
            {guests.map((g) => (
              <div key={g.id} className="rounded-xl border border-ink-100 p-3">
                <div className="flex items-center justify-between gap-2">
                  <div>
                    <div className="flex items-center gap-2">
                      <p className="text-sm font-medium text-ink-800">{g.full_name}</p>
                      {g.is_primary && <Badge className="bg-brand-50 text-brand-600">رئيسي</Badge>}
                    </div>
                    <p className="mt-0.5 text-xs text-ink-400">
                      {g.identity_type ? IDENTITY_TYPE_LABELS[g.identity_type] : "—"} · {maskId(g.identity_number_last4 ?? undefined)} · {g.nationality ?? "—"}
                      {g.relationship && !g.is_primary && ` · ${RELATIONSHIP_LABELS[g.relationship] ?? g.relationship}`}
                    </p>
                    <OperatorGuestReveal guestId={g.id} />
                    <p className="mt-0.5 flex flex-wrap items-center gap-1.5 text-xs text-ink-400">الحالة: {GUEST_VERIFICATION_LABELS[g.verification_status]}{!g.data_submitted && " · لم تُدخل البيانات"}{extraGuest(extra, g.id) && <GuestEntryBadge g={extraGuest(extra, g.id)!} />}</p>
                  </div>
                  {g.verification_status !== "verified" && g.verification_status !== "rejected" && (
                    <div className="flex flex-wrap justify-end gap-2">
                      {g.data_submitted && canApproveId && <button onClick={() => approveIdentity(g.id)} disabled={action === "identity_" + g.id} className="btn-accent text-xs">
                        {action === "identity_" + g.id ? <Spinner className="h-3.5 w-3.5" /> : <UserCheck className="h-3.5 w-3.5" />} اعتمد
                      </button>}
                      {canOffice && !["cancelled", "rejected", "closed", "checked_out", "no_show"].includes(detail.status) && <button onClick={() => setOfficeGuest({ open: true, guest: g })} className="btn-outline text-xs" data-testid={`office-enter-${g.id}`}>
                        <IdCard className="h-3.5 w-3.5" /> {g.data_submitted ? "تصحيح من الوثيقة" : "إدخال من الوثيقة"}
                      </button>}
                      {g.data_submitted && canApproveId && <button onClick={() => { setRejectingGuest(rejectingGuest === g.id ? null : g.id); setRejectReason(""); }} className="btn-danger text-xs">
                        <UserX className="h-3.5 w-3.5" /> رفض
                      </button>}
                    </div>
                  )}
                  {g.verification_status === "verified" && canOffice && !["cancelled", "rejected", "closed", "checked_out", "no_show"].includes(detail.status) && (
                    <button onClick={() => setOfficeGuest({ open: true, guest: g })} className="btn-ghost text-xs" data-testid={`office-correct-${g.id}`}><IdCard className="h-3.5 w-3.5" /> تصحيح بسبب</button>
                  )}
                  {g.verification_status === "verified" && <CheckCircle2 className="h-5 w-5 text-success-600" />}
                  {g.verification_status === "rejected" && <XCircle className="h-5 w-5 text-danger-500" />}
                </div>
                {rejectingGuest === g.id && (
                  <div className="mt-3 space-y-2 border-t border-ink-50 pt-3">
                    <label className="label">سبب الرفض (إلزامي)</label>
                    <textarea value={rejectReason} onChange={(e) => setRejectReason(e.target.value)} className="input" rows={2} placeholder="مثال: الوثيقة لا تطابق الاسم المدخل" />
                    <div className="flex gap-2">
                      <button onClick={() => rejectIdentity(g.id)} disabled={action === "reject_" + g.id || !rejectReason.trim()} className="btn-danger text-xs">
                        {action === "reject_" + g.id ? <Spinner className="h-3.5 w-3.5" /> : <UserX className="h-3.5 w-3.5" />} تأكيد الرفض
                      </button>
                      <button onClick={() => setRejectingGuest(null)} className="btn-outline text-xs">إلغاء</button>
                    </div>
                  </div>
                )}
              </div>
            ))}
            {/* 0058 (GUEST-07): the children under 15 — counted, not registered with a document */}
            <ChildrenRow r={detail} canEdit={canOffice && !["cancelled", "rejected", "closed", "checked_out", "no_show"].includes(detail.status)} onSaved={load} />
            {/* FRONT-11: each guest the booking counts but has not recorded yet has its own row and its own action */}
            {guestsReadable && !["cancelled", "rejected", "closed", "checked_out", "no_show"].includes(detail.status) && Array.from({ length: Math.max(0, registrationTarget(detail) - guests.length) }, (_, k) => (
              <div key={`missing-${k}`} className="flex flex-wrap items-center justify-between gap-2 rounded-xl border border-dashed border-warning-500/40 bg-warning-500/5 p-3" data-testid="missing-guest">
                <div>
                  <p className="text-sm font-medium text-ink-800">النزيل {guests.length + k + 1} — لم تُدخل بياناته</p>
                  <p className="mt-0.5 text-xs text-ink-500">عدد نزلاء الحجز {detail.adults + detail.companions}؛ يُسجَّل كل نزيل ببيانات وثيقته كاملة (15 سنة فأكثر) قبل الوصول.</p>
                </div>
                {canOffice && k === 0 && <button onClick={() => setOfficeGuest({ open: true, guest: null })} className="btn-outline text-xs"><IdCard className="h-3.5 w-3.5" /> إدخال من الوثيقة</button>}
              </div>
            ))}
            {guests.length === 0 && <p className="text-sm text-ink-400">{guestsReadable ? "لم تُسجّل بيانات النزلاء بعد." : "بيانات النزلاء غير معروضة لدورك."}</p>}
          </div>
          {guestsReadable && <p className="mt-3 rounded-lg bg-ink-50 px-3 py-2 text-xs text-ink-500">
            مساران: يدخل النزيل بياناته بنفسه ثم يطابقها المشرف مع الوثيقة الأصلية، أو يدخلها المكتب من الوثيقة الأصلية فتُعتمد فورًا باسمه. التصحيح بسبب ويُراجَع.
          </p>}
        </Card>

        {extra?.platform && <PlatformPanel d={extra} canCheck={role === "owner" || role === "manager" || role === "supervisor"} onChanged={load} />}
        {group && group.units.length > 1 && <div className="lg:col-span-2"><GroupPanel current={detail.id} group={group} /></div>}

        </div>
        <StageHeading k="payment" label="الحجز: السداد والوحدة" hint={canMoney ? "ما يخص المبلغ والوحدة قبل الوصول" : "الوحدة، والمبالغ لأصحاب الصلاحية المالية"} open={isOpen("payment")} done={finished.payment} onToggle={() => toggle("payment")} />
        <div className={isOpen("payment") ? "contents" : "hidden"} data-testid="res-group-payment">
        {/* Payment & Status */}
        <div className="space-y-4">
          {canMoney && <Card>
            <div className="mb-3 flex items-center gap-2">
              <CreditCard className="h-5 w-5 text-brand-600" />
              <h2 className="text-base font-semibold text-ink-800">السداد</h2>
            </div>
            <div className="grid grid-cols-1 gap-3 text-sm min-[320px]:grid-cols-2">
              <div><p className="text-xs text-ink-400">الإجمالي</p><p className="whitespace-nowrap font-medium text-ink-700">{formatCurrency(detail.total_halalas / 100)}</p></div>
              <div><p className="text-xs text-ink-400">المدفوع</p><p className="whitespace-nowrap font-medium text-success-600">{formatCurrency(detail.paid_halalas / 100)}</p></div>
              <div><p className="text-xs text-ink-400">المتبقي</p><p className="whitespace-nowrap font-medium text-warning-700">{formatCurrency(remaining / 100)}</p></div>
              <div><p className="text-xs text-ink-400">الحالة</p><p className="font-medium text-ink-700">{PAYMENT_STATUS_LABELS[detail.payment_status]}</p></div>
            </div>
            <p className="mt-3 rounded-lg bg-ink-50 px-3 py-2 text-xs text-ink-500">تُسجَّل الدفعات والتأمين والاسترداد من «الملخص المالي» أدناه — مسار واحد لكل حركة مالية، بسند مرقّم وقابل للتدقيق.</p>
          </Card>}

          <Card id="res-room" className="scroll-mt-20">
            <div className="mb-3 flex items-center gap-2">
              <DoorClosed className="h-5 w-5 text-brand-600" />
              <h2 className="text-base font-semibold text-ink-800">الوحدة</h2>
            </div>
            {detail.room ? (
              <p className="text-sm text-ink-700">
                وحدة {detail.room.room_number} · <span className="text-ink-400">{ROOM_STATUS_LABELS[detail.room.status] ?? detail.room.status}</span>
              </p>
            ) : !can("room.assign") ? (
              <p className="text-sm text-ink-500">لم تُخصَّص وحدة بعد.</p>   /* PERM-05: no assignment control for a role the server refuses */
            ) : (
              <div className="space-y-3">
                <div>
                  <label className="label">تخصيص وحدة ({detail.room_category?.name_ar ?? "النوع"})</label>
                  <select value={selectedRoom} onChange={(e) => setSelectedRoom(e.target.value)} className="input">
                    <option value="">اختيار وحدة متاحة</option>
                    {rooms.map((r) => <option key={r.id} value={r.id}>{r.room_number} · {ROOM_STATUS_LABELS[r.status] ?? r.status}</option>)}
                  </select>
                  {rooms.length === 0 && <p className="mt-1 text-xs text-ink-400">لا توجد وحدة من هذا النوع متاحة لكامل فترة الإقامة.</p>}
                </div>
                <button onClick={assignRoom} disabled={action === "assign" || !selectedRoom} className="btn-primary w-full text-sm">
                  {action === "assign" ? <Spinner className="h-4 w-4" /> : <DoorClosed className="h-4 w-4" />} تخصيص الوحدة
                </button>
              </div>
            )}
          </Card>
        </div>

        </div>
        <OfficeGuestDialog open={officeGuest.open} reservationId={detail.id} guest={officeGuest.guest} onClose={() => setOfficeGuest({ open: false, guest: null })} onDone={async () => { setOfficeGuest({ open: false, guest: null }); await load(); }} />
        <StaySummaryDialog open={summaryOpen} reservationId={detail.id} canRecord={can("checkin")} onClose={() => setSummaryOpen(false)} onChanged={load} />

        <StageHeading k="stay" label="الوصول والإقامة والمغادرة" hint="من تسجيل الوصول حتى الإغلاق" open={isOpen("stay")} done={finished.stay} onToggle={() => toggle("stay")} />
        <div className={isOpen("stay") ? "contents" : "hidden"} data-testid="res-group-stay">
        {/* The stay cycle (0033): Shomoos, the arrival, the code, the nights, the departure, the inspection, «مغلق» */}
        <div className="scroll-mt-20 lg:col-span-2" id="res-stay">
          <StayCycle reservationId={detail.id} branchId={detail.branch_id} refreshKey={tick} staleKey={elsewhere} onChanged={load} />
        </div>

        {/* Stay management & financial ledger (Zaaer core) */}
        <div className="scroll-mt-20 lg:col-span-2" id="res-ops">
          <ReservationOperations reservationId={detail.id} refreshKey={tick} onChanged={() => { setElsewhere((n) => n + 1); return load(); }} />
        </div>

        </div>
        <StageHeading k="log" label="السجل" hint="ما جرى على الحجز" />
        {/* Audit */}
        {(role === "owner" || role === "manager" || role === "supervisor") && (
          <Card className="lg:col-span-2">
            <div className="mb-3 flex items-center gap-2">
              <Sparkles className="h-5 w-5 text-ink-400" />
              <h2 className="text-base font-semibold text-ink-800">سجل العمليات</h2>
            </div>
            <AuditLog reservationId={detail.id} refreshKey={tick} />
          </Card>
        )}
      </div>
    </div>
  );
}

/** Groups the sections under the stages the progress strip above names. A finished stage folds, an unfinished one (and the one holding the next step) stays open; nothing is removed, re-gated or moved: folded sections stay mounted and one tap opens them. */
function StageHeading({ k, label, hint, open, done, onToggle }: { k: string; label: string; hint: string; open?: boolean; done?: boolean; onToggle?: () => void }) {
  const inner = (<>
    <h2 className="text-sm font-semibold text-rai-ink">{label}</h2>
    <span className="text-xs text-rai-ink-muted">{done ? "مكتمل" : hint}</span>
    {onToggle && <span className="ms-auto text-xs font-medium text-rai-action-ink">{open ? "طيّ" : "فتح"}</span>}
  </>);
  const cls = "flex w-full flex-wrap items-baseline gap-x-2 border-b border-rai-line pb-1 pt-2 lg:col-span-2";
  return onToggle
    ? <button type="button" onClick={onToggle} aria-expanded={!!open} className={cls + " min-h-[44px] text-right"} data-testid={`res-stage-${k}`} data-done={done ? "1" : "0"}>{inner}</button>
    : <div className={cls} data-testid={`res-stage-${k}`}>{inner}</div>;
}

const extraGuest = (extra: ReservationDetail | null, id: string) => extra?.guests?.find((x) => x.id === id) ?? null;

const AUDIT_LABELS: Record<string, string> = {
  // the stay cycle (0033)
  "reservation.checked_in": "تسجيل الوصول", "reservation.checked_out": "تسجيل المغادرة", "reservation.shomoos_registered": "تسجيل شموس",
  "reservation.shomoos_accepted": "قبول شموس", "reservation.inspected": "فحص المغادرة", "reservation.damage_charged": "رسم ضرر",
  "reservation.payment_exception": "سبب استمرار مع ليلة غير مدفوعة", "reservation.check_in_undone": "تراجع عن تسجيل الوصول",
  "reservation.stay_reopened": "إعادة فتح الإقامة", "reservation.cancel_undone": "تراجع عن الإلغاء", "reservation.closed": "إغلاق الإقامة",
  "reservation.unclosed": "العودة إلى «غادر»", "reservation.created": "إنشاء الحجز", "reservation.cancelled": "إلغاء الحجز",
  "reservation.departure_changed": "تغيير المغادرة", "reservation.room_switched": "تبديل الوحدة", "reservation.service_added": "إضافة خدمة", "reservation.total_changed": "تعديل الإجمالي",
  "voucher.receipt_created": "سند قبض", "voucher.deposit_created": "قبض تأمين", "voucher.refund_created": "استرداد", "voucher.deposit_refund_created": "رد تأمين",
  "voucher.deposit_apply_created": "تغطية من التأمين", "voucher.cancelled": "إلغاء سند", "invoice.issued": "إصدار فاتورة",
  approve_identity: "اعتماد مطابقة الهوية",
  reject_identity: "رفض مطابقة الهوية",
  // phase 5 (0038)
  "guest.entered_from_document": "إدخال بيانات نزيل من الوثيقة", "guest.corrected": "تصحيح بيانات نزيل", "reservation.hold_set": "وضع حظر على الحجز", "reservation.hold_lifted": "رفع الحظر عن الحجز",
  "reservation.platform_checked": "مطابقة مع المنصة", "reservation.platform_unchecked": "إلغاء المطابقة مع المنصة", "reservation.summary_signed": "توقيع ملخص الإقامة", guest_summary_accepted: "إقرار النزيل بملخص الإقامة",
  guest_data_submitted: "إدخال النزيل لبياناته",
  confirm_payment: "تأكيد السداد",
  confirm_gov_registration: "تأكيد التسجيل النظامي",
  assign_room: "تخصيص وحدة",
  approve_checkin: "اعتماد الدخول",
  deliver_access_code: "تسليم رمز الصندوق",
  deliver_keybox: "تسليم رمز الصندوق",
  mark_delivery_failed: "الإبلاغ عن فشل التسليم",
  checkout: "المغادرة",
  checkout_override: "مغادرة بتجاوز إداري",
};

function AuditLog({ reservationId, refreshKey }: { reservationId: string; refreshKey: number }) {
  const [events, setEvents] = useState<{ action: string; created_at: string; actor_id: string | null }[]>([]);
  useEffect(() => {
    let alive = true;
    (async () => {
      const { data } = await supabase.from("audit_events").select("action, created_at, actor_id").eq("entity_id", reservationId).order("created_at", { ascending: false }).limit(50);
      if (alive) setEvents((data as { action: string; created_at: string; actor_id: string | null }[]) ?? []);
    })();
    return () => { alive = false; };
  }, [reservationId, refreshKey]);

  return (
    <div className="space-y-2">
      {events.map((e, i) => (
        <div key={i} className="flex items-center justify-between text-xs text-ink-500">
          <span>{AUDIT_LABELS[e.action] ?? auditActionLabel(e.action)}</span>
          <span className="text-ink-400">{formatDateTime(e.created_at)}</span>
        </div>
      ))}
      {events.length === 0 && <p className="text-xs text-ink-400">لا توجد عمليات مسجّلة بعد.</p>}
    </div>
  );
}

/** 0058 (GUEST-07): the children under 15 on the booking, by age; the desk corrects them with a reason. */
function ChildrenRow({ r, canEdit, onSaved }: { r: { id: string; children_ages?: number[] | null }; canEdit: boolean; onSaved: () => void }) {
  const ages = r.children_ages ?? [];
  const [open, setOpen] = useState(false);
  const [text, setText] = useState(ages.join("، "));
  const [reason, setReason] = useState("");
  if (ages.length === 0 && !canEdit) return null;
  return (
    <div className="rounded-xl border border-ink-100 p-3" data-testid="children-row">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <p className="text-sm text-ink-700">{ages.length ? <>أطفال دون 15 سنة: <span className="font-semibold">{COUNT.child(ages.length)}</span> — الأعمار {ages.join("، ")}</> : "لا أطفال دون 15 سنة في الحجز"}</p>
        {canEdit && <button type="button" className="btn-ghost min-h-[44px] text-xs" onClick={() => { setText(ages.join("، ")); setReason(""); setOpen(true); }}>تعديل</button>}
      </div>
      <Modal open={open} title="الأطفال دون 15 سنة" onClose={() => setOpen(false)}>
        <ActionForm onSubmit={async () => {
          const list = latinDigits(text).split(/[\s,،]+/).filter(Boolean);
          if (list.some((x) => !/^\d{1,2}$/.test(x) || Number(x) > 14)) throw new Error("VALIDATION: child_age");
          await opsApi.setChildren(r.id, list.map(Number), reason); setOpen(false); onSaved();
        }}>
          <Field label="الأعمار (مفصولة بفاصلة)" hint="كل عمر من 0 إلى 14. يُحسبون في نزلاء الحجز ولا يُسجَّلون بوثيقة."><input className="input" dir="ltr" value={text} onChange={(e) => setText(e.target.value)} placeholder="7، 3" /></Field>
          <ReasonInput value={reason} onChange={setReason} />
          <Submit label="حفظ" onCancel={() => setOpen(false)} />
        </ActionForm>
      </Modal>
    </div>
  );
}
