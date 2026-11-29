/**
 * «تقويم الأسعار» (decision 33): unit types in rows, nights in columns, read right to left like Zaaer's calendar.
 * Each type shows how many of its units are free that night out of how many it has (red at zero), its price row, and —
 * when the type is priced by channel — the platforms' row. A night with no price in the calendar takes the type's base
 * price and shows it in grey. Past nights are for reading only. Prices are set on a cell, on selected cells, or on a
 * group (from–to × types × weekdays); nothing goes under the type's minimum; the owner or a manager edits, and every
 * edit is recorded with what it replaced. A price change never touches a stay already booked (its nights are fixed).
 *
 * 0158 (tranche 1): a «الأسعار / القيود» mode switch over the same grid. «القيود» are the stay rules of a night for a
 * unit type: a minimum stay on arrival (٢+), closed to arrival (✕ وصول) and stop sell (✕ بيع). They are set and cleared
 * on selected cells or a group exactly like prices, never on a past night, and they never touch a stay already booked.
 * When the server has no restrictions function yet (migration 0158 not applied) the switch and the controls stay hidden.
 */
import { useEffect, useMemo, useState } from "react";
import { CalendarRange, ChevronRight, ChevronLeft, Layers, X } from "lucide-react";
import { useBranchQuery } from "../../lib/useBranchQuery";
import { useBranch } from "../../lib/branch";
import { ratesApi, toArabicError, isMissingRpcFunction, type RateCalendar, type RateCategory, type RateRestriction, type SeasonRule, type SeasonPreview } from "../../lib/api";
import { isPermissionRefusal } from "../../lib/permissionRefusal";
import { SectionTitle, LoadingScreen, Card, ErrorBanner, LoadErrorCard, EmptyState, Badge } from "../../components/ui";
import { Modal, Field, ActionForm, Submit, MoneyInput, NumberInput, refusedFieldBlocks } from "../../components/forms";
import { BranchPicker } from "../../components/BranchPicker";
import { formatCurrency, todayISO, addDaysISO } from "../../lib/utils";

const WINDOW = 28;
const DAY_NAMES = ["الأحد", "الاثنين", "الثلاثاء", "الأربعاء", "الخميس", "الجمعة", "السبت"];
const dow = (night: string) => new Date(`${night}T00:00:00Z`).getUTCDay();
const sar = (h: number | null | undefined) => (h == null ? "—" : formatCurrency(h / 100));
/** A cell's price without the currency: 250 or 250.50 */
const short = (h: number) => (h % 100 === 0 ? String(h / 100) : (h / 100).toFixed(2));
type Row = "price" | "platform" | "restr";
type Cell = { category_id: string; night: string; row: Row };
const keyOf = (c: Cell) => `${c.category_id}|${c.night}|${c.row}`;
const NO_DATA: RateCalendar = { today: todayISO(), from: todayISO(), to: todayISO(), categories: [] };
/** The Arabic of a restriction, for a cell's accessible name (0158) */
function restrText(r: RateRestriction): string {
  const parts: string[] = [];
  if (r.min_stay != null) parts.push(`أقل إقامة ${r.min_stay === 2 ? "ليلتان" : `${r.min_stay} ليالٍ`}`);
  if (r.closed_to_arrival) parts.push("الوصول مغلق");
  if (r.stop_sell) parts.push("إيقاف بيع");
  return parts.length ? parts.join("، ") : "بلا قيود";
}

export default function AdminRates() {
  const [start, setStart] = useState(todayISO());
  const [tick, setTick] = useState(0);
  const [mode, setMode] = useState<"rates" | "restr" | "seasons">("rates");
  const [picked, setPicked] = useState<Map<string, Cell>>(new Map());
  const [anchor, setAnchor] = useState<Cell | null>(null);
  const [editing, setEditing] = useState(false);
  const [grouping, setGrouping] = useState(false);
  const [notice, setNotice] = useState<string | null>(null);

  // G24 (decision 40): the active branch's calendar for a 4-week window
  // «جميع الفروع» (owner): every branch's calendar, stacked and read-only; a price is only ever edited inside one branch
  const { branches, allBranches, setBranchId } = useBranch();
  const q = useBranchQuery<RateCalendar>(
    (branchId) => ratesApi.calendar(branchId, start, addDaysISO(start, WINDOW - 1)).then((c) => ({ ...c, categories: c.categories.map((x) => ({ ...x, branch_id: branchId })) })),
    [start, tick], NO_DATA,
    { merge: (parts) => ({ ...parts[0], categories: parts.flatMap((x) => x.categories) }) });
  const cal = q.data; const branchId = q.branchId;
  const branchName = (id?: string) => branches.find((b) => b.id === id)?.name_ar ?? "";
  const nights = useMemo(() => cal.categories[0]?.days.map((d) => d.night) ?? Array.from({ length: WINDOW }, (_, i) => addDaysISO(start, i)), [cal, start]);

  // 0158: the restrictions of the same window; null (function missing on this server) hides the mode switch — no error shown
  const restrQ = useBranchQuery<{ rows: RateRestriction[] } | null>(
    (b) => ratesApi.restrictions(b, start, addDaysISO(start, WINDOW - 1)).catch(() => null),
    [start, tick], null,
    { merge: (parts) => { const ok = parts.filter((p): p is { rows: RateRestriction[] } => !!p); return ok.length ? { rows: ok.flatMap((p) => p.rows) } : null; } });
  const restrMap = useMemo(() => { const m = new Map<string, RateRestriction>(); for (const r of restrQ.data?.rows ?? []) m.set(`${r.category_id}|${r.night}`, r); return m; }, [restrQ.data]);
  const restrOn = restrQ.data !== null;

  // seasons (قواعد للمواسم), bounded APPLY-only v1: named templates applied through the same per-night writes.
  // A server without the seasons migration, or an account without the «rates» grant, keeps the tab hidden — the
  // same degradation as the restrictions mode; a genuine fault surfaces.
  const seasonsQ = useBranchQuery<{ rows: SeasonRule[] } | null>(
    (b) => ratesApi.seasons(b).catch((e) => { if (isPermissionRefusal(e) || isMissingRpcFunction(e)) return null; throw e; }),
    [tick], null,
    { merge: (parts) => { const ok = parts.filter((p): p is { rows: SeasonRule[] } => !!p); return ok.length ? { rows: ok.flatMap((p) => p.rows) } : null; } });
  const seasonsOn = seasonsQ.data !== null;

  if (q.loading && !cal.categories.length) return <LoadingScreen />;
  const isPast = (night: string) => night < cal.today;
  const reload = () => { setPicked(new Map()); setAnchor(null); setTick((t) => t + 1); };
  const toggle = (cell: Cell, range: boolean) => {
    if (isPast(cell.night)) return;
    setPicked((m) => {
      const n = new Map(m);
      if (range && anchor && anchor.category_id === cell.category_id && anchor.row === cell.row) {
        const [a, b] = anchor.night <= cell.night ? [anchor.night, cell.night] : [cell.night, anchor.night];
        for (const night of nights) if (night >= a && night <= b && !isPast(night)) { const c = { ...cell, night }; n.set(keyOf(c), c); }
      } else if (n.has(keyOf(cell))) n.delete(keyOf(cell));
      else n.set(keyOf(cell), cell);
      return n;
    });
    setAnchor(cell);
  };
  const selection = [...picked.values()];

  return (
    <div>
      <SectionTitle title="تقويم الأسعار" subtitle={mode === "seasons" ? "قوالب موسمية مسماة تُطبَّق على المدى الذي تحدده: سعر و/أو قيود إقامة. معاينة إلزامية قبل أي تطبيق؛ ما عليه قيمة مكتوبة يُترك كما هو إلا إذا اخترت الكتابة فوقه، والتطبيق لا يمس حجزًا قائمًا ولا ليلة ماضية." : mode === "restr" ? "قيود الإقامة لكل نوع وليلة: أقل مدة عند الوصول، إغلاق الوصول، وإيقاف البيع. لا تمس حجزًا قائمًا." : "الأنواع في صفوف والليالي في أعمدة. الرمادي سعر النوع الأساسي (لا سعر في التقويم). تعديل الأسعار لا يمس حجزًا قائمًا."} action={<BranchPicker allowAll />} />
      {(restrOn || seasonsOn) && (
        <div className="mb-3 flex max-w-full flex-wrap gap-1 rounded-xl bg-rai-surface-sunken p-1 text-sm" role="tablist" data-testid="rates-modes">
          {restrOn && <>
            <button type="button" role="tab" aria-selected={mode === "rates"} onClick={() => { setMode("rates"); setPicked(new Map()); setAnchor(null); }} className={`min-h-[44px] rounded-lg px-3 py-1.5 ${mode === "rates" ? "bg-rai-surface font-medium text-rai-ink shadow-sm" : "text-rai-ink-muted"}`} data-testid="rates-mode-prices">الأسعار</button>
            <button type="button" role="tab" aria-selected={mode === "restr"} onClick={() => { setMode("restr"); setPicked(new Map()); setAnchor(null); }} className={`min-h-[44px] rounded-lg px-3 py-1.5 ${mode === "restr" ? "bg-rai-surface font-medium text-rai-ink shadow-sm" : "text-rai-ink-muted"}`} data-testid="rates-mode-restrictions">القيود</button>
          </>}
          {seasonsOn && <button type="button" role="tab" aria-selected={mode === "seasons"} onClick={() => { setMode("seasons"); setPicked(new Map()); setAnchor(null); }} className={`min-h-[44px] rounded-lg px-3 py-1.5 ${mode === "seasons" ? "bg-rai-surface font-medium text-rai-ink shadow-sm" : "text-rai-ink-muted"}`} data-testid="rates-mode-seasons">المواسم</button>}
        </div>
      )}
      {allBranches && <div className="mb-3 rounded-xl border-2 border-dashed px-3 py-2 text-sm" role="note" data-testid="rates-readonly-note"><b>عرض جميع الفروع للقراءة فقط.</b> الأرقام أدناه كما هي في كل فرع. لتعديل سعر اضغط «فتح الفرع للتعديل» بجانب النوع، أو اختر الفرع من القائمة أعلاه.</div>}
      {q.error && <div className="mb-4">{cal.categories.length ? <ErrorBanner message={q.error} /> : <LoadErrorCard message={q.error} onRetry={q.reload} />}</div>}
      {notice && <p className="mb-4 rounded-xl bg-success-500/10 px-3 py-2 text-sm text-success-600" role="status">{notice}</p>}

      {mode !== "seasons" && <div className="mb-3 flex flex-wrap items-center gap-2">
        <button type="button" className="btn-outline px-2 text-sm" onClick={() => setStart(addDaysISO(start, -14))} aria-label="الأسبوعان السابقان"><ChevronRight className="h-4 w-4" /></button>
        <button type="button" className="btn-outline text-sm" onClick={() => setStart(todayISO())}>اليوم</button>
        <button type="button" className="btn-outline px-2 text-sm" onClick={() => setStart(addDaysISO(start, 14))} aria-label="الأسبوعان التاليان"><ChevronLeft className="h-4 w-4" /></button>
        <input type="date" className="input w-auto py-1.5 text-sm" dir="ltr" value={start} onChange={(e) => e.target.value && setStart(e.target.value)} aria-label="بداية العرض" />
        <div className="flex-1" />
        {!allBranches && selection.length > 0 && <>
          <span className="text-sm text-ink-600">المحددة: {selection.length}</span>
          <button type="button" className="btn-ghost text-sm" onClick={() => setPicked(new Map())}><X className="h-4 w-4" /> إلغاء التحديد</button>
          <button type="button" className="btn-primary text-sm" onClick={() => setEditing(true)} data-testid="rates-edit-selected">تعديل المحدد</button>
        </>}
        {!allBranches && <button type="button" className="btn-outline text-sm" onClick={() => setGrouping(true)} disabled={!cal.categories.length}><Layers className="h-4 w-4" /> تعديل مجموعة</button>}
      </div>}

      {mode === "seasons" && allBranches && <p className="mb-3 rounded-xl border-2 border-dashed px-3 py-2 text-sm" role="note" data-testid="seasons-readonly-note">المواسم قوالب لفرع واحد وتُطبَّق فيه. اختر الفرع من القائمة أعلاه.</p>}
      {mode === "seasons" && branchId && !allBranches && <SeasonsPanel branchId={branchId} categories={cal.categories} onApplied={(msg) => { setNotice(msg); reload(); }} />}
      {mode !== "seasons" && <>
      {cal.categories.length === 0 ? (!q.error && <EmptyState icon={<CalendarRange className="h-10 w-10" />} title="لا توجد أنواع وحدات في هذا الفرع" description="أضف نوع وحدة أولًا من «أنواع الوحدات»." />) : (
        <Card className="overflow-x-auto p-0">
          <table className="border-separate border-spacing-0 text-xs" data-testid="rates-grid">
            <thead>
              <tr>
                <th className="sticky right-0 z-20 min-w-[7rem] border-b border-l border-ink-100 bg-white px-3 py-2 text-right font-semibold text-ink-700 sm:min-w-[13rem]">النوع</th>
                {nights.map((n) => (
                  <th key={n} className={`min-w-[3.6rem] border-b border-ink-100 px-1 py-1.5 text-center font-medium ${isPast(n) ? "bg-ink-50 text-ink-400" : dow(n) === 5 || dow(n) === 6 ? "bg-brand-50/60 text-brand-800" : "text-ink-600"}`}>
                    <div>{DAY_NAMES[dow(n)]}</div><div dir="ltr" className="text-[10px] opacity-80">{n.slice(8, 10)}/{n.slice(5, 7)}</div>
                  </th>
                ))}
              </tr>
            </thead>
            <tbody>
              {cal.categories.map((c) => mode === "restr"
                ? <RestrictionRows key={c.branch_id ? `${c.branch_id}:${c.id}` : c.id} c={c} past={isPast} picked={picked} onPick={toggle} readOnly={allBranches} restrOf={(night) => restrMap.get(`${c.id}|${night}`)} branchName={allBranches ? branchName(c.branch_id) : undefined} onOpen={c.branch_id ? () => setBranchId(c.branch_id!) : undefined} />
                : <TypeRows key={c.branch_id ? `${c.branch_id}:${c.id}` : c.id} c={c} past={isPast} picked={picked} onPick={toggle} readOnly={allBranches} branchName={allBranches ? branchName(c.branch_id) : undefined} onOpen={c.branch_id ? () => setBranchId(c.branch_id!) : undefined} />)}
            </tbody>
          </table>
        </Card>
      )}
      <p className="mt-3 text-[11px] text-ink-400">{mode === "restr"
        ? (!allBranches ? <>اضغط خانة لتحديدها، وShift مع الضغط لتحديد مدى في الصف نفسه. «٢+» أقل مدة إقامة عند الوصول في تلك الليلة، «✕ وصول» إغلاق الوصول، «✕ بيع» إيقاف البيع عن الليلة. القيد لا يمس حجزًا قائمًا.</> : <>«٢+» أقل مدة إقامة عند الوصول، «✕ وصول» إغلاق الوصول، «✕ بيع» إيقاف البيع.</>)
        : (!allBranches && <>اضغط خانة لتحديدها، وShift مع الضغط لتحديد مدى في الصف نفسه. «المتوفر» للعرض: الوحدات الفعّالة ناقص الحجوزات المؤكدة والمقيمة تلك الليلة. الأسبوعي والشهري والحد الأدنى في «أنواع الوحدات»؛ التأمين في إعدادات الفرع.</>)}</p>
      </>}

      <Modal open={editing} title={mode === "restr" ? `تعديل قيود المحدد (${selection.length})` : `تعديل المحدد (${selection.length})`} onClose={() => setEditing(false)}>
        {editing && branchId && mode === "rates" && <EditSelection branchId={branchId} cells={selection} categories={cal.categories} onDone={(n) => { setEditing(false); setNotice(`حُدِّثت الخانات: ${n}.`); reload(); }} />}
        {editing && branchId && mode === "restr" && <EditRestrictions branchId={branchId} cells={selection} onDone={(n) => { setEditing(false); setNotice(`حُدِّثت الخانات: ${n}.`); reload(); }} />}
      </Modal>
      <Modal open={grouping} title={mode === "restr" ? "تعديل قيود مجموعة" : "تعديل مجموعة"} onClose={() => setGrouping(false)} wide>
        {grouping && branchId && mode === "rates" && <GroupEdit branchId={branchId} today={cal.today} categories={cal.categories} onDone={(n) => { setGrouping(false); setNotice(`حُدِّثت الخانات: ${n}.`); reload(); }} />}
        {grouping && branchId && mode === "restr" && <GroupEditRestrictions branchId={branchId} today={cal.today} categories={cal.categories} onDone={(n) => { setGrouping(false); setNotice(`حُدِّثت الخانات: ${n}.`); reload(); }} />}
      </Modal>
    </div>
  );
}

function TypeRows({ c, past, picked, onPick, readOnly = false, branchName, onOpen }: { c: RateCategory; past: (night: string) => boolean; picked: Map<string, Cell>; onPick: (cell: Cell, range: boolean) => void; readOnly?: boolean; branchName?: string; onOpen?: () => void }) {
  const rows: Row[] = c.price_mode === "by_channel" ? ["price", "platform"] : ["price"];
  const label = (r: Row) => (r === "platform" ? "سعر المنصات" : c.price_mode === "by_channel" ? "سعر النظام" : "السعر");
  return (
    <>
      <TypeHeader c={c} readOnly={readOnly} branchName={branchName} onOpen={onOpen} past={past} />
      {rows.map((r) => (
        <tr key={r}>
          <th scope="row" className="sticky right-0 z-10 border-l border-ink-100 bg-white px-3 py-1 text-right text-[11px] font-medium text-ink-500">{label(r)}</th>
          {c.days.map((d) => {
            const v = r === "price" ? d.price : d.platform_price;
            const shown = v ?? (r === "platform" ? d.price ?? c.base_price : c.base_price);
            const cell: Cell = { category_id: c.id, night: d.night, row: r };
            const on = picked.has(keyOf(cell)); const isPast = past(d.night);
            return (
              <td key={d.night} className="px-0.5 py-0.5">
                {readOnly ? <span role="text" aria-disabled="true" aria-label={`${c.name} ${label(r)} ${d.night}`} data-testid="rates-cell" className={`block w-full px-1 py-1.5 text-center tabular-nums ${isPast || v == null ? "opacity-50" : "font-semibold"}`}>{short(shown)}</span> : <button type="button" disabled={isPast} onClick={(e) => onPick(cell, e.shiftKey)}
                  aria-pressed={on} aria-label={`${c.name} ${label(r)} ${d.night}`} data-testid="rates-cell"
                  className={`w-full px-1 py-1.5 text-center tabular-nums rounded-lg transition ${isPast ? "cursor-default bg-ink-50 text-ink-400" : on ? "bg-brand-600 font-semibold text-white" : v != null ? "bg-white font-semibold text-ink-800 ring-1 ring-inset ring-ink-100 hover:ring-brand-300" : "bg-ink-50/60 text-ink-400 hover:bg-ink-100"}`}>
                  {short(shown)}
                </button>}
              </td>
            );
          })}
        </tr>
      ))}
    </>
  );
}

/** The type's name row with its availability count per night — shared by both modes */
function TypeHeader({ c, readOnly = false, branchName, onOpen, past }: { c: RateCategory; readOnly?: boolean; branchName?: string; onOpen?: () => void; past: (night: string) => boolean }) {
  return (
    <tr data-testid="rates-type" data-type={c.name}>
      <th scope="row" className="sticky right-0 z-10 border-l border-t border-ink-100 bg-white px-3 pb-1 pt-2 text-right align-top font-normal">
        <div className="font-semibold text-ink-800">{c.name}</div>
        {readOnly && branchName && <div className="mt-0.5 flex flex-wrap items-center gap-1"><Badge testId="rates-branch">{branchName}</Badge>{onOpen && <button type="button" className="btn-ghost shrink-0 whitespace-nowrap p-1 text-[11px]" onClick={onOpen} data-testid="rates-open-branch" aria-label={`فتح فرع ${c.name} لتعديل الأسعار`}>فتح الفرع للتعديل</button>}</div>}
        <div className={`mt-0.5 text-[10px] leading-4 text-ink-400 ${readOnly ? "hidden sm:block" : ""}`}>
          الأساسي {sar(c.base_price)}{c.min_nightly != null && <> · الأدنى {sar(c.min_nightly)}</>}
          {(c.weekly_price != null || c.monthly_price != null) && <div>{c.weekly_price != null && <>أسبوعي {sar(c.weekly_price)}</>}{c.weekly_price != null && c.monthly_price != null && " · "}{c.monthly_price != null && <>شهري {sar(c.monthly_price)}</>}</div>}
          <div>المتوفر من {c.units}</div>
        </div>
      </th>
      {c.days.map((d) => (
        <td key={d.night} className={`border-t border-ink-100 px-1 pt-2 text-center font-medium ${past(d.night) ? "bg-ink-50 text-ink-400" : d.available === 0 ? "text-danger-600" : "text-ink-500"}`} data-testid="rates-available">
          {d.available}/{c.units}
        </td>
      ))}
    </tr>
  );
}

/** 0158: the restrictions row of a type — one cell per night with its min-stay, closed-arrival and stop-sell marks */
function RestrictionRows({ c, past, picked, onPick, readOnly = false, restrOf, branchName, onOpen }: { c: RateCategory; past: (night: string) => boolean; picked: Map<string, Cell>; onPick: (cell: Cell, range: boolean) => void; readOnly?: boolean; restrOf: (night: string) => RateRestriction | undefined; branchName?: string; onOpen?: () => void }) {
  return (
    <>
      <TypeHeader c={c} readOnly={readOnly} branchName={branchName} onOpen={onOpen} past={past} />
      <tr>
        <th scope="row" className="sticky right-0 z-10 border-l border-rai-line bg-rai-surface px-3 py-1 text-right text-[11px] font-medium text-rai-ink-muted">القيود</th>
        {c.days.map((d) => {
          const r = restrOf(d.night);
          const cell: Cell = { category_id: c.id, night: d.night, row: "restr" };
          const on = picked.has(keyOf(cell)); const isPast = past(d.night);
          const label = `${c.name} القيود ${d.night}: ${r ? restrText(r) : "بلا قيود"}`;
          const marks = r ? (
            <span className="flex min-h-[2.25rem] w-full flex-col items-center justify-center gap-0.5 leading-none">
              {r.min_stay != null && <span className="text-sm font-bold tabular-nums text-rai-sky" data-testid="restr-mark-minstay">{r.min_stay}+</span>}
              {r.closed_to_arrival && <span className="text-[9px] font-medium text-rai-warning" data-testid="restr-mark-arrival">✕ وصول</span>}
              {r.stop_sell && <span className="text-[9px] font-medium text-rai-danger" data-testid="restr-mark-stopsell">✕ بيع</span>}
            </span>
          ) : <span className="block min-h-[2.25rem]" />;
          return (
            <td key={d.night} className="px-0.5 py-0.5">
              {readOnly ? <span role="text" aria-disabled="true" aria-label={label} data-testid="restr-cell" data-night={d.night} data-type={c.name} className={`block w-full rounded-lg px-0.5 py-0.5 text-center ${isPast ? "opacity-50" : ""}`}>{marks}</span>
                : <button type="button" disabled={isPast} onClick={(e) => onPick(cell, e.shiftKey)} title={label}
                  aria-pressed={on} aria-label={label} data-testid="restr-cell" data-night={d.night} data-type={c.name}
                  className={`w-full rounded-lg px-0.5 py-0.5 text-center transition ${isPast ? "cursor-default bg-rai-surface-sunken opacity-50" : on ? "bg-rai-action text-rai-action-ink [&_*]:!text-rai-action-ink" : r ? "bg-rai-danger-tint ring-1 ring-inset ring-rai-danger" : "bg-rai-surface-sunken hover:ring-1 hover:ring-rai-line-strong"}`}>
                  {marks}
                </button>}
            </td>
          );
        })}
      </tr>
    </>
  );
}

/** 0158: the full restriction state applied to every selected cell; «مسح» removes all three rules from them */
function RestrictionFields({ minStay, setMinStay, cta, setCta, ss, setSs }: { minStay: number | null; setMinStay: (n: number | null) => void; cta: boolean; setCta: (v: boolean) => void; ss: boolean; setSs: (v: boolean) => void }) {
  return (
    <div className="space-y-3">
      <Field label="أقل مدة إقامة عند الوصول (ليلتان فأكثر)" hint="فارغ = بلا حد أدنى. يقيس ليالي الحجز الذي يبدأ في هذه الليلة.">
        <NumberInput value={minStay} onChange={setMinStay} placeholder="مثال: 2" testId="restr-min-stay" />
      </Field>
      <label className="flex items-center gap-2 text-sm"><input type="checkbox" className="h-4 w-4 accent-brand-600" checked={cta} onChange={(e) => setCta(e.target.checked)} data-testid="restr-cta" /> إغلاق الوصول في هذه الليلة</label>
      <label className="flex items-center gap-2 text-sm"><input type="checkbox" className="h-4 w-4 accent-brand-600" checked={ss} onChange={(e) => setSs(e.target.checked)} data-testid="restr-stop-sell" /> إيقاف البيع في هذه الليلة (لا يشملها أي حجز)</label>
    </div>
  );
}

function EditRestrictions({ branchId, cells, onDone }: { branchId: string; cells: Cell[]; onDone: (changed: number) => void }) {
  const [minStay, setMinStay] = useState<number | null>(null); const [cta, setCta] = useState(false); const [ss, setSs] = useState(false); const [reason, setReason] = useState("");
  const strip = () => cells.map(({ category_id, night }) => ({ category_id, night }));
  async function save(clear: boolean) {
    if (!clear && minStay != null && minStay < 2) throw new Error("VALIDATION: min_stay");
    const r = await ratesApi.setRestrictions(clear
      ? { branch_id: branchId, cells: strip(), clear: true, reason: reason.trim() || undefined }
      : { branch_id: branchId, cells: strip(), min_stay: minStay, clear_min_stay: minStay == null, closed_to_arrival: cta, stop_sell: ss, reason: reason.trim() || undefined });
    onDone(r.changed);
  }
  return (
    <ActionForm onSubmit={() => save(false)}>
      <div className="space-y-3">
        <p className="rounded-xl bg-rai-surface-sunken px-3 py-2 text-xs text-rai-ink-muted">تُطبَّق هذه القيود كاملة على كل الخانات المحددة ({cells.length}). القيد لا يمس حجزًا قائمًا، ويُسجَّل ما استبدله.</p>
        <RestrictionFields minStay={minStay} setMinStay={setMinStay} cta={cta} setCta={setCta} ss={ss} setSs={setSs} />
        <Field label="ملاحظة (اختياري)"><input className="input" value={reason} onChange={(e) => setReason(e.target.value)} placeholder="مثال: موسم الإجازة" /></Field>
      </div>
      <div className="mt-5 flex flex-wrap gap-2">
        <Submit label="حفظ القيود" />
        <ClearRestrictionsButton onClear={() => save(true)} />
      </div>
    </ActionForm>
  );
}

/** «مسح القيود»: runs inside the same form so its errors show there too. */
function ClearRestrictionsButton({ onClear }: { onClear: () => Promise<void> }) {
  const [busy, setBusy] = useState(false); const [err, setErr] = useState<string | null>(null);
  return (
    <>
      <button type="button" className="btn-outline" disabled={busy} data-testid="restr-clear" onClick={async (ev) => { if (refusedFieldBlocks(setErr, ev.currentTarget.closest("form") ?? document)) return; setBusy(true); setErr(null); try { await onClear(); } catch (e) { setErr(toArabicError(e)); } finally { setBusy(false); } }}>مسح القيود</button>
      {err && <span className="w-full text-sm text-rai-danger" role="alert">{err}</span>}
    </>
  );
}

function GroupEditRestrictions({ branchId, today, categories, onDone }: { branchId: string; today: string; categories: RateCategory[]; onDone: (changed: number) => void }) {
  const [from, setFrom] = useState(today); const [to, setTo] = useState(addDaysISO(today, 30));
  const [types, setTypes] = useState<Set<string>>(new Set(categories.map((c) => c.id)));
  const [days, setDays] = useState<Set<number>>(new Set([0, 1, 2, 3, 4, 5, 6]));
  const [mode, setMode] = useState<"set" | "clear">("set");
  const [minStay, setMinStay] = useState<number | null>(null); const [cta, setCta] = useState(false); const [ss, setSs] = useState(false); const [reason, setReason] = useState("");
  const chosen = categories.filter((c) => types.has(c.id));
  const flip = <T,>(s: Set<T>, v: T) => { const n = new Set(s); if (n.has(v)) n.delete(v); else n.add(v); return n; };
  return (
    <ActionForm onSubmit={async () => {
      if (!chosen.length) throw new Error("VALIDATION: categories");
      if (days.size === 0) throw new Error("VALIDATION: cells");   // no weekday chosen: nothing to change (an empty list would mean every day)
      if (mode === "set" && minStay != null && minStay < 2) throw new Error("VALIDATION: min_stay");
      const r = await ratesApi.setRestrictions({ branch_id: branchId, from, to, category_ids: chosen.map((c) => c.id), weekdays: days.size === 7 ? [] : [...days],
        ...(mode === "clear" ? { clear: true } : { min_stay: minStay, clear_min_stay: minStay == null, closed_to_arrival: cta, stop_sell: ss }), reason: reason.trim() || undefined });
      onDone(r.changed);
    }}>
      <div className="grid gap-3 sm:grid-cols-2">
        <Field label="من"><input type="date" className="input" dir="ltr" min={today} value={from} onChange={(e) => setFrom(e.target.value)} /></Field>
        <Field label="إلى"><input type="date" className="input" dir="ltr" min={from} value={to} onChange={(e) => setTo(e.target.value)} /></Field>
      </div>
      <fieldset className="mt-3">
        <legend className="label">الأنواع</legend>
        <div className="flex flex-wrap gap-2">
          {categories.map((c) => (
            <label key={c.id} className={`flex cursor-pointer items-center gap-1.5 rounded-xl border px-3 py-1.5 text-sm ${types.has(c.id) ? "border-rai-action bg-rai-sky-tint text-rai-ink" : "border-rai-line text-rai-ink-muted"}`}>
              <input type="checkbox" className="h-4 w-4 accent-brand-600" checked={types.has(c.id)} onChange={() => setTypes(flip(types, c.id))} />{c.name}
            </label>
          ))}
        </div>
      </fieldset>
      <fieldset className="mt-3">
        <legend className="label">أيام الأسبوع</legend>
        <div className="flex flex-wrap gap-1.5">
          {DAY_NAMES.map((n, i) => (
            <button key={n} type="button" aria-pressed={days.has(i)} onClick={() => setDays(flip(days, i))}
              className={`rounded-lg border px-2.5 py-1 text-xs ${days.has(i) ? "border-rai-action bg-rai-sky-tint font-medium text-rai-ink" : "border-rai-line text-rai-ink-muted"}`}>{n}</button>
          ))}
        </div>
      </fieldset>
      <div className="mt-4 flex gap-4 text-sm">
        <label className="flex items-center gap-1.5"><input type="radio" name="restr-mode" checked={mode === "set"} onChange={() => setMode("set")} /> تحديد قيود</label>
        <label className="flex items-center gap-1.5"><input type="radio" name="restr-mode" checked={mode === "clear"} onChange={() => setMode("clear")} /> مسح القيود</label>
      </div>
      {mode === "set" && <div className="mt-3"><RestrictionFields minStay={minStay} setMinStay={setMinStay} cta={cta} setCta={setCta} ss={ss} setSs={setSs} />
        <p className="mt-2 rounded-xl bg-rai-surface-sunken px-3 py-2 text-xs text-rai-ink-muted">تُطبَّق هذه القيود كاملة على كل ليالي المدى للأنواع المختارة. القيد لا يمس حجزًا قائمًا.</p></div>}
      <div className="mt-3"><Field label="ملاحظة (اختياري)"><input className="input" value={reason} onChange={(e) => setReason(e.target.value)} placeholder="مثال: صيانة مجدولة" /></Field></div>
      <Submit label={mode === "clear" ? "مسح القيود" : "تطبيق القيود"} />
    </ActionForm>
  );
}

function EditSelection({ branchId, cells, categories, onDone }: { branchId: string; cells: Cell[]; categories: RateCategory[]; onDone: (changed: number) => void }) {
  const hasPrice = cells.some((c) => c.row === "price"); const hasPlatform = cells.some((c) => c.row === "platform");
  const [price, setPrice] = useState<number | null>(null); const [platform, setPlatform] = useState<number | null>(null); const [reason, setReason] = useState("");
  const mins = [...new Set(cells.map((c) => c.category_id))].map((id) => categories.find((x) => x.id === id)).filter((x): x is RateCategory => !!x && x.min_nightly != null);
  const strip = (row: Row) => cells.filter((c) => c.row === row).map(({ category_id, night }) => ({ category_id, night }));
  async function save(clear: boolean) {
    let changed = 0;
    if (hasPrice) {
      if (!clear && (price == null || price <= 0)) throw new Error("VALIDATION: price");
      changed += (await ratesApi.set({ branch_id: branchId, cells: strip("price"), ...(clear ? { clear: "price" as const } : { price_halalas: price }), reason: reason.trim() || undefined })).changed;
    }
    if (hasPlatform) {
      if (!clear && (platform == null || platform <= 0)) throw new Error("VALIDATION: price");
      changed += (await ratesApi.set({ branch_id: branchId, cells: strip("platform"), ...(clear ? { clear: "platform" as const } : { platform_price_halalas: platform }), reason: reason.trim() || undefined })).changed;
    }
    onDone(changed);
  }
  return (
    <ActionForm onSubmit={() => save(false)}>
      <div className="space-y-3">
        {hasPrice && <Field label="السعر لليلة"><MoneyInput valueHalalas={price} onChange={setPrice} /></Field>}
        {hasPlatform && <Field label="سعر المنصات لليلة" hint="يُقترح عند إدخال حجز منصة، ولا يُرسل إلى المنصات."><MoneyInput valueHalalas={platform} onChange={setPlatform} /></Field>}
        {mins.length > 0 && <p className="text-xs text-ink-500">الحد الأدنى: {mins.map((m) => `${m.name} ${sar(m.min_nightly)}`).join(" · ")}</p>}
        <Field label="ملاحظة (اختياري)"><input className="input" value={reason} onChange={(e) => setReason(e.target.value)} placeholder="مثال: موسم الإجازة" /></Field>
      </div>
      <div className="mt-5 flex flex-wrap gap-2">
        <Submit label="حفظ" />
        <ClearButton onClear={() => save(true)} />
      </div>
    </ActionForm>
  );
}

/** «إرجاع للسعر الأساسي»: runs inside the same form so its errors show there too. */
function ClearButton({ onClear }: { onClear: () => Promise<void> }) {
  const [busy, setBusy] = useState(false); const [err, setErr] = useState<string | null>(null);
  return (
    <>
      <button type="button" className="btn-outline" disabled={busy} onClick={async () => { setBusy(true); setErr(null); try { await onClear(); } catch (e) { setErr(toArabicError(e)); } finally { setBusy(false); } }}>إرجاع للسعر الأساسي</button>
      {err && <span className="w-full text-sm text-danger-600" role="alert">{err}</span>}
    </>
  );
}

function GroupEdit({ branchId, today, categories, onDone }: { branchId: string; today: string; categories: RateCategory[]; onDone: (changed: number) => void }) {
  const [from, setFrom] = useState(today); const [to, setTo] = useState(addDaysISO(today, 30));
  const [types, setTypes] = useState<Set<string>>(new Set(categories.map((c) => c.id)));
  const [days, setDays] = useState<Set<number>>(new Set([0, 1, 2, 3, 4, 5, 6]));
  const [mode, setMode] = useState<"set" | "clear">("set");
  const [price, setPrice] = useState<number | null>(null); const [platform, setPlatform] = useState<number | null>(null); const [reason, setReason] = useState("");
  const chosen = categories.filter((c) => types.has(c.id)); const anyChannel = chosen.some((c) => c.price_mode === "by_channel");
  const flip = <T,>(s: Set<T>, v: T) => { const n = new Set(s); if (n.has(v)) n.delete(v); else n.add(v); return n; };
  return (
    <ActionForm onSubmit={async () => {
      if (!chosen.length) throw new Error("VALIDATION: categories");
      if (days.size === 0) throw new Error("VALIDATION: cells");   // no weekday chosen: nothing to change (an empty list would mean every day)
      if (mode === "set" && price == null && platform == null) throw new Error("VALIDATION: price");
      const r = await ratesApi.set({ branch_id: branchId, from, to, category_ids: chosen.map((c) => c.id), weekdays: days.size === 7 ? [] : [...days],
        ...(mode === "clear" ? { clear: true } : { price_halalas: price ?? undefined, platform_price_halalas: anyChannel ? platform ?? undefined : undefined }), reason: reason.trim() || undefined });
      onDone(r.changed);
    }}>
      <div className="grid gap-3 sm:grid-cols-2">
        <Field label="من"><input type="date" className="input" dir="ltr" min={today} value={from} onChange={(e) => setFrom(e.target.value)} /></Field>
        <Field label="إلى"><input type="date" className="input" dir="ltr" min={from} value={to} onChange={(e) => setTo(e.target.value)} /></Field>
      </div>
      <fieldset className="mt-3">
        <legend className="label">الأنواع</legend>
        <div className="flex flex-wrap gap-2">
          {categories.map((c) => (
            <label key={c.id} className={`flex cursor-pointer items-center gap-1.5 rounded-xl border px-3 py-1.5 text-sm ${types.has(c.id) ? "border-brand-500 bg-brand-50 text-brand-800" : "border-ink-100 text-ink-600"}`}>
              <input type="checkbox" className="h-4 w-4 accent-brand-600" checked={types.has(c.id)} onChange={() => setTypes(flip(types, c.id))} />{c.name}
            </label>
          ))}
        </div>
      </fieldset>
      <fieldset className="mt-3">
        <legend className="label">أيام الأسبوع</legend>
        <div className="flex flex-wrap gap-1.5">
          {DAY_NAMES.map((n, i) => (
            <button key={n} type="button" aria-pressed={days.has(i)} onClick={() => setDays(flip(days, i))}
              className={`rounded-lg border px-2.5 py-1 text-xs ${days.has(i) ? "border-brand-500 bg-brand-50 font-medium text-brand-800" : "border-ink-100 text-ink-500"}`}>{n}</button>
          ))}
        </div>
      </fieldset>
      <div className="mt-4 flex gap-4 text-sm">
        <label className="flex items-center gap-1.5"><input type="radio" name="mode" checked={mode === "set"} onChange={() => setMode("set")} /> تحديد سعر</label>
        <label className="flex items-center gap-1.5"><input type="radio" name="mode" checked={mode === "clear"} onChange={() => setMode("clear")} /> إرجاع للسعر الأساسي</label>
      </div>
      {mode === "set" && (
        <div className="mt-3 grid gap-3 sm:grid-cols-2">
          <Field label="السعر لليلة"><MoneyInput valueHalalas={price} onChange={setPrice} /></Field>
          {anyChannel && <Field label="سعر المنصات لليلة" hint="للأنواع المسعّرة «مختلف للمنصات» فقط."><MoneyInput valueHalalas={platform} onChange={setPlatform} /></Field>}
        </div>
      )}
      {chosen.some((c) => c.min_nightly != null) && <p className="mt-2 text-xs text-ink-500">الحد الأدنى: {chosen.filter((c) => c.min_nightly != null).map((c) => `${c.name} ${sar(c.min_nightly)}`).join(" · ")}</p>}
      <div className="mt-3"><Field label="ملاحظة (اختياري)"><input className="input" value={reason} onChange={(e) => setReason(e.target.value)} placeholder="مثال: أسعار رمضان" /></Field></div>
      <Submit label={mode === "clear" ? "إرجاع للأساسي" : "تطبيق"} />
    </ActionForm>
  );
}

/** the season's payload in one readable line */
function seasonPayloadText(s: SeasonRule): string {
  const parts: string[] = [];
  if (s.price_halalas != null) parts.push(`السعر ${sar(s.price_halalas)}`);
  if (s.min_stay != null) parts.push(`أقل إقامة ${s.min_stay === 2 ? "ليلتان" : `${s.min_stay} ليالٍ`}`);
  if (s.closed_to_arrival) parts.push("إغلاق الوصول");
  if (s.stop_sell) parts.push("إيقاف البيع");
  return parts.join("، ");
}

/** «المواسم» (bounded APPLY-only v1): named templates; applying one goes through the same per-night writes as a
 *  manual group edit, only ever after a mandatory preview whose counts the server rechecks before writing. */
function SeasonsPanel({ branchId, categories, onApplied }: { branchId: string; categories: RateCategory[]; onApplied: (msg: string) => void }) {
  const [tick, setTick] = useState(0);
  const q = useBranchQuery<{ rows: SeasonRule[] }>((b) => ratesApi.seasons(b), [tick], { rows: [] });
  const [creating, setCreating] = useState(false);
  const [applying, setApplying] = useState<SeasonRule | null>(null);
  const [deleting, setDeleting] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const reload = () => setTick((t) => t + 1);
  const catName = (id: string) => categories.find((c) => c.id === id)?.name ?? "نوع محذوف";
  async function del(s: SeasonRule) {
    setError(null); setDeleting(s.id);
    try { await ratesApi.seasonDelete(s.id); onApplied(`حُذف قالب الموسم «${s.name}» (قالب فقط، لم تتغيّر أي قيمة في التقويم).`); }
    catch (e) { setError(toArabicError(e)); }
    finally { setDeleting(null); }
  }
  return (
    <Card className="p-4" data-testid="seasons-panel">
      <div className="mb-3 flex flex-wrap items-center justify-between gap-2">
        <h3 className="font-semibold text-rai-ink">قوالب المواسم</h3>
        <button type="button" className="btn-primary text-sm" onClick={() => setCreating(true)} data-testid="seasons-new">موسم جديد</button>
      </div>
      {q.error && <div className="mb-2"><ErrorBanner message={q.error} /></div>}
      {error && <p className="mb-2 text-sm text-rai-danger" role="alert">{error}</p>}
      {!q.error && q.data.rows.length === 0 && <EmptyState icon={<CalendarRange className="h-8 w-8" />} title="لا قوالب مواسم بعد" description="أنشئ قالبًا باسم موسم (مثال: رمضان، الإجازة الصيفية) يحمل سعرًا و/أو قيود إقامة، ثم طبّقه على مداه بعد معاينة إلزامية." />}
      <ul className="space-y-2">
        {q.data.rows.map((s) => (
          <li key={s.id} className="flex flex-wrap items-center gap-x-3 gap-y-1 rounded-xl border border-rai-line px-3 py-2 text-sm" data-testid="season-row">
            <span className="font-medium text-rai-ink">{s.name}</span>
            <span dir="ltr" className="text-xs text-rai-ink-muted">{s.from_date} ← {s.to_date}</span>
            <span className="text-xs text-rai-ink-muted">{s.category_ids ? s.category_ids.map(catName).join("، ") : "كل الأنواع"} · {s.weekdays ? s.weekdays.map((d) => DAY_NAMES[d]).join("، ") : "كل الأيام"}</span>
            <span className="text-xs text-rai-ink">{seasonPayloadText(s)}</span>
            {!s.enabled && <Badge>معطّل</Badge>}
            <div className="ms-auto flex gap-2">
              <button type="button" className="btn-outline px-2 py-1 text-xs" onClick={() => setApplying(s)} data-testid="season-apply">معاينة وتطبيق</button>
              <button type="button" className="btn-ghost px-2 py-1 text-xs text-rai-danger" disabled={deleting === s.id} onClick={() => del(s)} data-testid="season-delete">حذف</button>
            </div>
          </li>
        ))}
      </ul>
      <Modal open={creating} title="موسم جديد" onClose={() => setCreating(false)} wide>
        {creating && <SeasonCreate branchId={branchId} categories={categories} onDone={() => { setCreating(false); onApplied("أُنشئ قالب الموسم. لم تتغيّر أي قيمة في التقويم؛ طبّقه بعد المعاينة."); reload(); }} />}
      </Modal>
      <Modal open={!!applying} title={applying ? `تطبيق الموسم «${applying.name}»` : ""} onClose={() => setApplying(null)} wide>
        {applying && <SeasonApply season={applying} onDone={(msg) => { setApplying(null); onApplied(msg); reload(); }} />}
      </Modal>
    </Card>
  );
}

/** «موسم جديد»: the template only. It changes nothing until it is applied, so saving it needs no preview. */
function SeasonCreate({ branchId, categories, onDone }: { branchId: string; categories: RateCategory[]; onDone: () => void }) {
  const [name, setName] = useState("");
  const [from, setFrom] = useState(todayISO()); const [to, setTo] = useState(addDaysISO(todayISO(), 30));
  const [types, setTypes] = useState<Set<string>>(new Set());
  const [days, setDays] = useState<Set<number>>(new Set());
  const [price, setPrice] = useState<number | null>(null);
  const [minStay, setMinStay] = useState<number | null>(null); const [cta, setCta] = useState(false); const [ss, setSs] = useState(false);
  const [reason, setReason] = useState("");
  const flip = <T,>(s: Set<T>, v: T) => { const n = new Set(s); if (n.has(v)) n.delete(v); else n.add(v); return n; };
  return (
    <ActionForm onSubmit={async () => {
      if (!name.trim()) throw new Error("VALIDATION: season_name");
      if (to < from) throw new Error("VALIDATION: season_dates");
      if (minStay != null && minStay < 2) throw new Error("VALIDATION: min_stay");
      if (price == null && minStay == null && !cta && !ss) throw new Error("VALIDATION: season_payload");
      await ratesApi.seasonSave({ branch_id: branchId, name: name.trim(), from_date: from, to_date: to,
        category_ids: types.size ? [...types] : null, weekdays: days.size ? [...days] : null,
        price_halalas: price, min_stay: minStay, closed_to_arrival: cta || null, stop_sell: ss || null, reason: reason.trim() || undefined });
      onDone();
    }}>
      <Field label="اسم الموسم"><input className="input" value={name} onChange={(e) => setName(e.target.value)} placeholder="مثال: رمضان" data-testid="season-name" /></Field>
      <div className="mt-3 grid gap-3 sm:grid-cols-2">
        <Field label="من"><input type="date" className="input" dir="ltr" value={from} onChange={(e) => setFrom(e.target.value)} data-testid="season-from" /></Field>
        <Field label="إلى"><input type="date" className="input" dir="ltr" value={to} onChange={(e) => setTo(e.target.value)} data-testid="season-to" /></Field>
      </div>
      <fieldset className="mt-3">
        <legend className="label">الأنواع</legend>
        <p className="mb-1.5 text-xs text-rai-ink-muted">بلا اختيار: كل أنواع الفرع.</p>
        <div className="flex flex-wrap gap-2">
          {categories.map((c) => (
            <label key={c.id} className={`flex cursor-pointer items-center gap-1.5 rounded-xl border px-3 py-1.5 text-sm ${types.has(c.id) ? "border-rai-action bg-rai-sky-tint text-rai-ink" : "border-rai-line text-rai-ink-muted"}`}>
              <input type="checkbox" className="h-4 w-4 accent-brand-600" checked={types.has(c.id)} onChange={() => setTypes(flip(types, c.id))} />{c.name}
            </label>
          ))}
        </div>
      </fieldset>
      <fieldset className="mt-3">
        <legend className="label">أيام الأسبوع</legend>
        <p className="mb-1.5 text-xs text-rai-ink-muted">بلا اختيار: كل الأيام.</p>
        <div className="flex flex-wrap gap-1.5">
          {DAY_NAMES.map((n, i) => (
            <button key={n} type="button" aria-pressed={days.has(i)} onClick={() => setDays(flip(days, i))}
              className={`rounded-lg border px-2.5 py-1 text-xs ${days.has(i) ? "border-rai-action bg-rai-sky-tint font-medium text-rai-ink" : "border-rai-line text-rai-ink-muted"}`}>{n}</button>
          ))}
        </div>
      </fieldset>
      <div className="mt-4 grid gap-3 sm:grid-cols-2">
        <Field label="السعر (اختياري)"><MoneyInput valueHalalas={price} onChange={setPrice} placeholder="يُترك فارغًا: لا يغيّر الأسعار" /></Field>
        <div><RestrictionFields minStay={minStay} setMinStay={setMinStay} cta={cta} setCta={setCta} ss={ss} setSs={setSs} /></div>
      </div>
      <p className="mt-3 rounded-xl bg-rai-surface-sunken px-3 py-2 text-xs text-rai-ink-muted">القالب لا يغيّر شيئًا بنفسه؛ تطبيقه يحتاج معاينة إلزامية بعدها. القيود والسعر تُطبَّق معًا على كل ليالي المدى والأنواع المختارة، ولا تمس حجزًا قائمًا ولا ليلة ماضية.</p>
      <div className="mt-3"><Field label="ملاحظة (اختياري)"><input className="input" value={reason} onChange={(e) => setReason(e.target.value)} placeholder="مثال: أسعار الموسم المعتمدة" /></Field></div>
      <Submit label="حفظ القالب" />
    </ActionForm>
  );
}

/** «معاينة وتطبيق»: the manager always confirms numbers from a fresh preview; the server recomputes them under locks
 *  and refuses the write if the calendar moved in between (VALIDATION: preview_stale — the dialog then re-previews). */
function SeasonApply({ season, onDone }: { season: SeasonRule; onDone: (msg: string) => void }) {
  const [overwrite, setOverwrite] = useState(false);
  const [reason, setReason] = useState("");
  const [tick, setTick] = useState(0);
  const [preview, setPreview] = useState<SeasonPreview | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  useEffect(() => {
    let live = true; setLoading(true); setError(null);
    ratesApi.seasonPreview({ season_id: season.id, overwrite })
      .then((p) => { if (live) setPreview(p); })
      .catch((e) => { if (live) { setPreview(null); setError(toArabicError(e)); } })
      .finally(() => { if (live) setLoading(false); });
    return () => { live = false; };
  }, [season.id, overwrite, tick]);
  return (
    <div>
      <p className="mb-3 rounded-xl bg-rai-surface-sunken px-3 py-2 text-xs text-rai-ink-muted">
        يُطبَّق «{seasonPayloadText(season)}» على المدى <span dir="ltr">{season.from_date} ← {season.to_date}</span>. النتيجة مطابقة لتعديل مجموعة يدوي بالقيم نفسها، ويُسجَّل التطبيق باسم الموسم. لا يمس حجزًا قائمًا ولا ليلة ماضية.
      </p>
      {loading && <p className="mb-3 text-sm text-rai-ink-muted" role="status">تُحسب المعاينة…</p>}
      {error && <p className="mb-3 text-sm text-rai-danger" role="alert">{error}</p>}
      {preview && !loading && (
        <div className="mb-3 rounded-xl border border-rai-line px-3 py-2 text-sm" data-testid="season-preview">
          <p>سيُكتب <b data-testid="season-preview-total">{preview.would_write}</b> خانة، منها <b data-testid="season-preview-change">{preview.change}</b> خانة يغيّرها الموسم مباشرة.</p>
          <p data-testid="season-preview-conflicts-line">
            خانات عليها قيم مكتوبة تختلف عن الموسم: <b data-testid="season-preview-conflicts">{preview.conflicts}</b>
            {preview.conflicts > 0 && (preview.overwrite ? " — ستُكتب فوقها لأنك اخترت الكتابة فوق القيم." : " — ستُترك كما هي ولا تدخل في المجموع.")}
          </p>
        </div>
      )}
      {preview && !loading && (
        <ActionForm onSubmit={async () => {
          try {
            const r = await ratesApi.seasonApply({ season_id: season.id, overwrite, expected_digest: preview.digest, reason: reason.trim() || undefined });
            onDone(`طُبِّق الموسم «${season.name}»: كُتبت ${r.cells} خانة${r.conflicts_skipped ? `، وتُركت ${r.conflicts_skipped} خانة عليها قيم مكتوبة` : ""}.`);
          } catch (e) {
            setTick((t) => t + 1);   // the calendar moved: show the fresh preview before any retry
            throw e;
          }
        }}>
          <label className="mb-3 flex items-center gap-1.5 text-sm"><input type="checkbox" className="h-4 w-4 accent-brand-600" checked={overwrite} onChange={(e) => setOverwrite(e.target.checked)} data-testid="season-overwrite" /> الكتابة فوق الخانات التي عليها قيم مكتوبة</label>
          <Field label="ملاحظة (اختياري)"><input className="input" value={reason} onChange={(e) => setReason(e.target.value)} placeholder="مثال: تطبيق أسعار الموسم" /></Field>
          <div className="mt-5"><Submit label="تأكيد التطبيق" /></div>
        </ActionForm>
      )}
    </div>
  );
}
