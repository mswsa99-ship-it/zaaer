import { Link } from "react-router-dom";
import { Sunrise, RefreshCw, Sparkles, ConciergeBell, Wallet, Wrench, Workflow } from "lucide-react";
import { useBranchQuery } from "../lib/useBranchQuery";
import { useBranch } from "../lib/branch";
import { aiOpsBriefing, type Briefing } from "../lib/api";
import { Card, Spinner, ErrorBanner } from "./ui";
import { formatDateTime } from "../lib/utils";
import { compactBriefing } from "../lib/briefingCompact";

type Area = "coordination" | "reception" | "finance" | "ops";
const AREAS: { id: Area; label: string; icon: typeof Wrench }[] = [
  { id: "coordination", label: "التنسيق بين الأقسام", icon: Workflow }, { id: "reception", label: "الاستقبال", icon: ConciergeBell },
  { id: "finance", label: "المالية", icon: Wallet }, { id: "ops", label: "التشغيل", icon: Wrench },
];
/** Which team's desk an alert belongs to: set by the alert, else by the page it points to. Reading only; the link just opens the page. */
function areaOf(i: { area?: Area; link?: string }): Area {
  if (i.area) return i.area;
  if (i.link === "/staff/arrivals" || i.link === "/staff/reservations") return "reception";
  if (i.link === "/staff/payments" || i.link === "/staff/followups") return "finance";
  return "ops";
}

/** Morning briefing: deterministic prioritized items from the ops context + optional AI recommendations. */
export function DailyBriefing({ compact = false }: { compact?: boolean } = {}) {
  // G24 (decision 40): the active branch's briefing only — switching branch clears it, a late answer is dropped
  // «جميع الفروع» (owner): every branch's briefing, each line named by its branch; the single-branch view is unchanged
  const { branches, allBranches } = useBranch();
  const nameOf = (id: string) => branches.find((x) => x.id === id)?.name_ar ?? "";
  const q = useBranchQuery<Briefing | null>(async (branchId) => {
    const r = await aiOpsBriefing(branchId);
    return allBranches ? { ...r, headline: `${nameOf(branchId)}: ${r.headline}`, items: r.items.map((i) => ({ ...i, key: i.key ? `${branchId}:${i.key}` : i.key, text: `${nameOf(branchId)}: ${i.text}` })) } : r;
  }, [allBranches], null, {
    merge: (parts) => {
      const ok = parts.filter((x): x is Briefing => !!x);
      if (ok.length === 0) return null;
      const lv = { critical: 0, warning: 1, info: 2 } as const;
      return { ...ok[0], headline: "جميع الفروع: " + ok.map((x) => x.headline).join(" · "), items: ok.flatMap((x) => x.items).sort((a, b) => lv[a.level] - lv[b.level]), insights: null, mode: "deterministic" as Briefing["mode"] };
    },
  });
  const b = q.data, error = q.error, loading = q.loading || q.refreshing, load = q.reload;
  const dot = { critical: "bg-danger-500", warning: "bg-warning-500", info: "bg-brand-400" } as const;
  if (compact) {
    // unified home: the evidence-based alerts stay (read-only), only the critical and warning lines, shortest first; the full briefing is one tap away
    const cb = compactBriefing(b?.items ?? []);
    const hot = cb.hot;
    if (error) return <div className="mb-3"><ErrorBanner message={error} /></div>;
    if (!b) return loading ? <div className="mb-3 py-2 text-center"><Spinner /></div> : null;
    if (!cb.show) return null;
    const crit = cb.critical;
    const shown = hot;
    return (
      <section className="mb-3 rounded-2xl border border-rai-warning bg-rai-warning-tint px-3 py-2" aria-label="تنبيهات ذكية" data-testid="briefing-compact">
        <h2 className="flex items-center gap-2 text-sm font-semibold text-rai-warning"><Sunrise className="h-4 w-4" aria-hidden="true" /> تنبيهات اليوم {hot.length > 0 && <span className="text-xs font-normal">· {crit > 0 ? `${crit} حرجة · ` : ""}{hot.length} تحتاج انتباهًا</span>}</h2>
        {(cb.stale || cb.unavailable > 0) && (
          <p className="mt-1 text-xs font-medium text-rai-ink" data-testid="briefing-compact-caveat">
            {cb.stale && "قراءة غير محدّثة: قد لا تعكس الأرقام حالة الآن. "}{cb.unavailable > 0 && `${cb.unavailable === 1 ? "فحص واحد غير متاح" : `${cb.unavailable} فحوص غير متاحة`}: لم يصل مدخله، فلا يعني غيابه أن الوضع سليم.`}
          </p>
        )}
        <ul className="mt-1 space-y-1">
          {shown.slice(0, 3).map((i, k) => (
            <li key={k} className="flex items-start gap-2 text-sm text-rai-ink">
              <span className={`mt-1.5 h-2 w-2 shrink-0 rounded-full ${dot[i.level]}`} aria-hidden="true" />
              <span className="min-w-0 flex-1 break-words">{i.level === "critical" && <span className="font-semibold">حرج: </span>}{i.text}{i.stale && <span className="ms-1 text-xs text-rai-ink-muted">(قراءة قديمة)</span>}</span>
            </li>
          ))}
        </ul>
        <Link to="/staff/dashboard" className="mt-1 inline-flex min-h-[44px] items-center text-sm font-medium text-rai-action-ink hover:underline" data-testid="briefing-compact-more">{hot.length > 3 ? `عرض كل التنبيهات (${hot.length}) والتفاصيل` : "التفاصيل والأدلة"}</Link>
      </section>
    );
  }
  return (
    <Card>
      <div className="mb-3 flex items-center justify-between">
        <h2 className="flex items-center gap-2 text-base font-semibold text-ink-800"><Sunrise className="h-5 w-5 text-warning-500" /> إحاطة اليوم</h2>
        <button onClick={load} className="btn-ghost min-h-[44px] min-w-[44px]" aria-label="تحديث"><RefreshCw className={`h-4 w-4 ${loading ? "animate-spin" : ""}`} /></button>
      </div>
      {error && <ErrorBanner message={error} />}
      {!b && loading && <div className="py-6 text-center"><Spinner /></div>}
      {b && (
        <>
          <p className="text-sm font-medium text-ink-700">{b.headline}</p>
          <div className="mt-3 space-y-4" data-testid="briefing-areas">
            {AREAS.map((g) => {
              const rows = b.items.filter((i) => areaOf(i) === g.id);
              if (!rows.length) return null;
              const hot = rows.filter((i) => i.level !== "info").length;
              return (
                <section key={g.id} aria-label={g.label} data-area={g.id}>
                  <h3 className="mb-1.5 flex items-center gap-2 text-sm font-semibold"><g.icon className="h-4 w-4" aria-hidden="true" />{g.label}<span className="text-xs font-normal opacity-80">{hot > 0 ? `· ${hot} تحتاج انتباهًا` : "· للعلم فقط"}</span></h3>
                  <ul className="space-y-2">
                    {[...rows.filter((i) => i.level !== "info"), ...rows.filter((i) => i.level === "info")].map((i, k) => (
                      <li key={k} className={`flex items-start gap-2 text-sm text-ink-700${i.level === "info" ? " opacity-75" : ""}`}>
                        <span className={`mt-1.5 h-2 w-2 shrink-0 rounded-full ${dot[i.level]}`} />
                        <span className="min-w-0 flex-1 break-words">{i.text}{i.level === "info" && <span className="ms-2 text-[11px]">({i.horizon === "upcoming" ? "قادم" : i.horizon === "unavailable" ? "غير متاح" : "للعلم"})</span>}{i.why && <span className="mt-0.5 block text-[11px] opacity-75">{i.why}</span>}{i.link && <Link to={i.link} className="mt-1 flex min-h-[44px] w-fit min-w-[44px] items-center text-xs text-brand-600 hover:underline">فتح</Link>}</span>
                      </li>
                    ))}
                  </ul>
                </section>
              );
            })}
          </div>
          {b.insights && <div className="mt-4 rounded-xl bg-brand-50 p-3 text-sm text-brand-900"><p className="mb-1 flex items-center gap-1 text-xs font-semibold text-brand-700"><Sparkles className="h-3.5 w-3.5" /> توصيات المساعد (للمراجعة البشرية)</p><p className="whitespace-pre-wrap">{b.insights}</p></div>}
          <p className="mt-3 text-[11px] text-ink-400">{b.date} · {b.generated_at ? `آخر تحديث ${formatDateTime(b.generated_at)}` : ""} · {b.mode === "ai" ? "إحاطة مع توصيات ذكية" : "إحاطة مبنية على بيانات النظام مباشرة"}</p>
        </>
      )}
    </Card>
  );
}
