import "./StaffDashboard.typography.css";
import { COUNT, arabicCount } from "../../lib/utils";
import { canOpen } from "../../lib/nav";
import { useReservations } from "../../lib/hooks";
import { ReservationCardRow } from "../../components/ReservationCard";
import { SectionTitle, LoadingScreen, EmptyState, LoadErrorCard, ErrorBanner } from "../../components/ui";
import { CalendarClock, UserCheck, CreditCard, KeyRound, BookCheck, LogIn, BellRing } from "lucide-react";
import { Link } from "react-router-dom";
import { DailyBriefing } from "../../components/DailyBriefing";
import { BranchPicker } from "../../components/BranchPicker";
import { useBranchQuery } from "../../lib/useBranchQuery";
import { mergeDailySummary, mergeFollowups } from "../../lib/allBranches";
import { opsApi, stayApi, type DailySummary, type StayFollowups } from "../../lib/api";
import { formatCurrency, todayISO } from "../../lib/utils";
import { useAuth } from "../../lib/auth";
import { ShiftBoard, type BoardTile, type BoardRow } from "../../components/ShiftBoard";
import { ReviewBanner } from "../../components/ReviewBanner";
import { useReviewSummary } from "../../lib/reviewAlerts";

/**
 * «مركز العمليات». `embedded` (unified home): only the role's «ينتظرك الآن» board, the review banner and the follow-ups banner, under the
 * units board, with the units board's own daily summary passed in (one fetch). /staff/dashboard keeps the full page.
 */
export default function StaffDashboard({ embedded = false, summary }: { embedded?: boolean; summary?: DailySummary | null } = {}) {
  const { data: arrivals, loading: l1, error: e1, reload: r1 } = useReservations({ todayOnly: true });
  const { data: all, loading: l2, error: e2, reload: r2 } = useReservations();
  // G24 (decision 40): the active branch's summary only; it refreshes when the reservation count changes
  const sumQ = useBranchQuery<DailySummary | null>((branchId) => (embedded ? Promise.resolve(null) : opsApi.dailySummary(branchId)), [all.length, embedded], null, { merge: mergeDailySummary });
  const sum = embedded ? (summary ?? null) : sumQ.data;
  // 0033: what waits for a decision today (the money roles; the server refuses the others)
  const { permissions, profile, can, canFull } = useAuth();
  const followRole = permissions.seesMoney;
  const fuQ = useBranchQuery<StayFollowups | null>((branchId) => (followRole ? stayApi.followups(branchId) : Promise.resolve(null)), [all.length, followRole], null, { merge: mergeFollowups });
  const fu = fuQ.data;
  const review = useReviewSummary(true);   // the owner: what waits for review, and the monitors when due (decision 54)

  if (l1 || l2) return embedded ? null : <LoadingScreen />;
  const listError = e1 ?? e2;
  if (listError && all.length === 0 && arrivals.length === 0) {
    if (embedded) return <div className="mb-4"><ErrorBanner message={listError} /></div>;
    return (
      <div className="ops-type-trial">
        <SectionTitle title="مركز العمليات" subtitle="نظرة سريعة على حالات اليوم" action={<BranchPicker allowAll />} />
        <LoadErrorCard message={listError} onRetry={() => { r1(); r2(); sumQ.reload(); }} />
      </div>
    );
  }

  const pendingIdentity = all.filter((r) => r.identity_status === "data_submitted" || r.identity_status === "pending_supervisor");
  const pendingPayment = all.filter((r) => r.payment_status === "pending");
  // ready to arrive: today's stay, identity matched, Shomoos accepted — the money and the unit are checked at the arrival itself
  const today = todayISO();
  const readyForApproval = all.filter((r) => ["confirmed", "pending_verification"].includes(r.status) && r.check_in <= today && r.check_out > today && r.identity_status === "verified" && !!r.shomoos_accepted_at);
  const delivered = all.filter((r) => r.status === "checked_in" && (r.access_status === "delivered" || r.access_status === "acknowledged" || r.access_status === "key_handed"));

  const stats = [
    { label: "وصول اليوم", value: arrivals.length, icon: CalendarClock, to: "/staff/arrivals", color: "bg-brand-50 text-brand-600" },
    { label: "بانتظار المطابقة", value: pendingIdentity.length, icon: UserCheck, to: "/staff/identity-verification", color: "bg-warning-500/10 text-warning-700" },
    ...(permissions.seesMoney ? [{ label: "بانتظار الدفع", value: pendingPayment.length, icon: CreditCard, to: "/staff/payments", color: "bg-danger-500/10 text-danger-600" }] : []),
    { label: "جاهز لتسجيل الوصول", value: readyForApproval.length, icon: LogIn, to: "/staff/access-approvals", color: "bg-accent-500/10 text-accent-700" },
    { label: "استلموا الرمز أو المفتاح", value: delivered.length, icon: KeyRound, to: "/staff/access-approvals", color: "bg-success-500/10 text-success-600" },
    { label: "إجمالي الحجوزات", value: all.length, icon: BookCheck, to: "/staff/reservations", color: "bg-ink-100 text-ink-600" },
  ];

  // 6.1 (U14): the day starts with what waits for this role
  const role = profile?.role ?? "";
  const open = (to: string) => canOpen(role, to, { can, canFull });
  const toArriveRows = (list: typeof all): BoardRow[] => list.slice(0, 6).map((r) => ({ r, action: permissions.seesMoney && r.payment_status && r.payment_status !== "paid" ? "collect" : "arrive" }));
  const followCount = fu ? fu.overdue.length + fu.departed_open.length + fu.late_departures.length : 0;
  const tiles: BoardTile[] = [];
  let board: { title: string; subtitle: string; rowsTitle: string; rows: BoardRow[] };
  if (role === "housekeeping") {
    board = { title: "مهام اليوم", subtitle: "الوحدات التي تنتظر التنظيف", rowsTitle: "الوحدات التي تنتظر التنظيف", rows: [] };
    if (sum) tiles.push({ key: "dirty", label: "وحدات للتنظيف", value: sum.units.dirty, to: "/staff/housekeeping", tone: sum.units.dirty > 0 ? "warning" : undefined },
      { key: "hk-open", label: "مهام مفتوحة", value: sum.housekeeping.open, to: "/staff/housekeeping" },
      { key: "hk-unassigned", label: "بلا مكلّف", value: sum.housekeeping.unassigned, to: "/staff/housekeeping" });
  } else if (role === "finance") {
    board = { title: "المراجعة والإقفال", subtitle: "ما ينتظر المالية اليوم", rowsTitle: "بانتظار الدفع", rows: pendingPayment.slice(0, 6).map((r) => ({ r, action: "collect" as const })) };
    tiles.push({ key: "unpaid", label: "بانتظار الدفع", value: pendingPayment.length, to: "/staff/payments", tone: pendingPayment.length > 0 ? "warning" : undefined },
      { key: "followups", label: "متابعة الإقامات", value: followCount, to: "/staff/followups" },
      { key: "day-close", label: "إقفال اليوم", value: "افتح", to: "/staff/day-close" });
  } else if (role === "owner" || role === "manager") {
    board = { title: "الاعتمادات والتنبيهات", subtitle: "ما ينتظر قرارك اليوم", rowsTitle: "جاهز لتسجيل الوصول", rows: toArriveRows(readyForApproval) };
    tiles.push({ key: "approvals", label: "جاهز لتسجيل الوصول", value: readyForApproval.length, to: "/staff/access-approvals" },
      { key: "identity", label: "بانتظار المطابقة", value: pendingIdentity.length, to: "/staff/identity-verification", tone: pendingIdentity.length > 0 ? "warning" : undefined },
      { key: "alerts", label: "تنبيهات الإقامات", value: followCount, to: "/staff/followups", tone: followCount > 0 ? "danger" : undefined },
      { key: "review", label: "بحاجة لمراجعة", value: review?.open ?? 0, to: "/admin/review" });
  } else {
    board = { title: "بداية الوردية", subtitle: "ما ينتظر الاستقبال اليوم", rowsTitle: "وصول اليوم", rows: toArriveRows(arrivals) };
    tiles.push({ key: "arrivals", label: "الوصول اليوم", value: arrivals.length, to: "/staff/arrivals" },
      { key: "departures", label: "المغادرة اليوم", value: sum ? `${sum.departures.done}/${sum.departures.expected + sum.departures.done}` : "—", to: "/staff/journey" },
      { key: "unpaid", label: "غير مدفوع", value: pendingPayment.length, to: "/staff/payments", tone: pendingPayment.length > 0 ? "warning" : undefined },
      { key: "dirty", label: "وحدات للتنظيف", value: sum ? sum.units.dirty : "—", to: "/staff/housekeeping" });
  }
  const shownTiles = tiles.filter((t) => open(t.to));

  return (
    <div className={embedded ? "ops-type-trial max-lg:contents" : "ops-type-trial"} data-testid={embedded ? "ops-center-embedded" : undefined}>
      {!embedded && <SectionTitle title="مركز العمليات" subtitle="نظرة سريعة على حالات اليوم" action={<BranchPicker allowAll />} />}
      {/* unified home on a phone: the role's actions (tiles, rows, review and follow-up banners) come before the units, the compact alerts after them */}
      <div className={embedded ? "max-lg:order-1" : undefined} data-testid={embedded ? "ops-actions" : undefined}>
      <ShiftBoard role={role} title={board.title} subtitle={board.subtitle} tiles={shownTiles} rowsTitle={board.rowsTitle} rows={board.rows} compact={embedded} moreTo={canOpen(profile?.role, "/staff/arrivals", { can, canFull }) ? "/staff/arrivals" : "/staff/reservations"} />
      <ReviewBanner summary={review} />
      {listError && <div className="mb-4"><ErrorBanner message={listError} /></div>}
      {fu && fu.overdue.length + fu.departed_open.length + fu.late_departures.length > 0 && (
        <Link to="/staff/followups" className="mb-4 flex flex-wrap items-center gap-x-4 gap-y-1 rounded-xl border border-warning-500/30 bg-warning-500/10 px-4 py-3 text-sm text-warning-700 hover:shadow-sm" data-testid="followups-banner">
          <span className="flex items-center gap-2 font-medium"><BellRing className="h-4 w-4" /> متابعة الإقامات</span>
          {fu.overdue.length > 0 && <span>{COUNT.stay(fu.overdue.length)} بليلة غير مدفوعة بعد موعدها</span>}
          {fu.departed_open.length > 0 && <span>{arabicCount(fu.departed_open.length, ["مغادرة واحدة لم تُغلق", "مغادرتان لم تُغلقا", "مغادرات لم تُغلق", "مغادرة لم تُغلق"])}</span>}
          {fu.late_departures.length > 0 && <span>{arabicCount(fu.late_departures.length, ["إقامة واحدة تجاوزت", "إقامتان تجاوزتا", "إقامات تجاوزت", "إقامة تجاوزت"])} موعد المغادرة</span>}
        </Link>
      )}

      </div>
      {embedded && <div className="max-lg:order-3" data-testid="ops-alerts"><DailyBriefing compact /></div>}
      {embedded ? <Link to="/staff/dashboard" className="mb-4 inline-flex min-h-[44px] items-center text-sm font-medium text-rai-action-ink hover:underline max-lg:order-3" data-testid="ops-center-full">مركز العمليات الكامل</Link> : <>
      <div className="mb-6 grid gap-4 lg:grid-cols-3">
        <div className="ops-briefing lg:col-span-2"><DailyBriefing /></div>
        <div className="grid grid-cols-2 gap-3 content-start">
          {!sum && sumQ.error && <div className="col-span-2"><LoadErrorCard message={sumQ.error} onRetry={sumQ.reload} /></div>}
          {sum && [
            { l: "الإشغال", v: `${sum.occupancy_pct}%`, to: "/staff/rooms" },
            { l: "جاهزة للدخول", v: sum.units.ready, to: "/staff/rooms" },
            { l: "تحتاج تنظيفًا", v: sum.units.dirty, to: "/staff/housekeeping" },
            // FRONT-05: «تمت من المجموع» — a guest still in the unit keeps the tile from reading as finished
            { l: sum.departures.expected > 0 ? `مغادرة اليوم — لم يغادر بعد: ${sum.departures.expected}` : "مغادرة اليوم", v: `${sum.departures.done}/${sum.departures.done + sum.departures.expected}`, to: "/staff/reservations" },
            // 0052 (PERM-01): the money tiles only for a role that sees money (the server leaves finance out otherwise)
            ...(sum.finance ? [
              { l: "متبقٍ على المقيمين", v: formatCurrency(sum.finance.outstanding_in_house / 100), to: "/staff/reservations" },
              { l: "تأمينات محتجزة", v: formatCurrency(sum.finance.deposits_held / 100), to: "/admin/finance" },
            ] : []),
          ].map((t) => <Link key={t.l} to={t.to} className="card p-3 hover:shadow-md"><p className="text-lg font-bold text-ink-800" dir="ltr">{t.v}</p><p className="ops-summary-label text-[11px] text-ink-400">{t.l}</p></Link>)}
        </div>
      </div>

      <div className="mb-8 grid grid-cols-2 gap-3 lg:grid-cols-6">
        {stats.filter((s) => canOpen(profile?.role, s.to, { can, canFull })).map((s) => (   /* PERM-05: no tile that opens a refusal */
          <Link key={s.label} to={s.to} className="card flex flex-col gap-2 p-4 transition-all hover:shadow-md">
            <div className={`flex h-9 w-9 items-center justify-center rounded-lg ${s.color}`}>
              <s.icon className="h-5 w-5" />
            </div>
            <p className="min-w-0 break-words text-xl font-bold tabular-nums text-ink-800 sm:text-2xl">{s.value}</p>
            <p className="ops-stat-label text-xs text-ink-400">{s.label}</p>
          </Link>
        ))}
      </div>

      <SectionTitle level={2} title="وصول اليوم" subtitle={COUNT.booking(arrivals.length)} />
      {arrivals.length === 0 ? (
        <EmptyState icon={<CalendarClock className="h-10 w-10" />} title="لا توجد وصولات اليوم" />
      ) : (
        <div className="ops-reservations space-y-3">
          {arrivals.map((r) => <ReservationCardRow key={r.id} r={r} />)}
        </div>
      )}

      {readyForApproval.length > 0 && (
        <>
          <div className="mt-8" />
          <SectionTitle level={2} title="جاهز لتسجيل الوصول" subtitle={`اكتملت هويته وشموس: ${readyForApproval.length}`} action={<Link to="/staff/access-approvals" className="text-sm text-brand-600">عرض الكل</Link>} />
          <div className="ops-reservations space-y-3">
            {readyForApproval.slice(0, 5).map((r) => <ReservationCardRow key={r.id} r={r} />)}
          </div>
        </>
      )}
      </>}
    </div>
  );
}
