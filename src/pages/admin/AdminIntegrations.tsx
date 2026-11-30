import { useEffect, useState } from "react";
import { Link } from "react-router-dom";
import { supabase, isDemo } from "../../lib/supabase";
import { aiHealth, whatsappApi } from "../../lib/api";
import { isFreeTierError, providerErrorHint } from "../../lib/providerErrors";
import { COUNT } from "../../lib/utils";
import { settleProbes } from "../../lib/probes";
import { SectionTitle, Card, Badge, Spinner, ErrorBanner } from "../../components/ui";
import { Plug, Check, Clock, AlertCircle, XCircle } from "lucide-react";

type Status = "connected" | "awaiting" | "future" | "disabled" | "error" | "checking";

interface Integration { name: string; status: Status; description: string; link?: string }

const STATIC: Integration[] = [
  { name: "مزود الدفع الإلكتروني", status: "awaiting", description: "بانتظار اعتماد مزود محلي", link: "/admin/payment-providers" },
  { name: "جهاز نقاط البيع (POS)", status: "awaiting", description: "يدوي حاليًا" },
  { name: "الفوترة الإلكترونية", status: "future", description: "تكامل مستقبلي مشروط بالمتطلبات" },
  { name: "التكامل الحكومي (شموس/الرصد)", status: "future", description: "مشروط بالتصاريح وواجهات الربط الرسمية" },
];

export default function AdminIntegrations() {
  const [ai, setAi] = useState<Integration>({ name: "مزود الذكاء الاصطناعي (Gemini)", status: "checking", description: "جارٍ الفحص…", link: "/admin/ai-settings" });
  const [db, setDb] = useState<Integration>({ name: "قاعدة البيانات (Supabase)", status: "checking", description: "قاعدة البيانات والمصادقة وRealtime" });
  const [wa, setWa] = useState<Integration>({ name: "واتساب الفروع (WhatsApp Business)", status: "checking", description: "جارٍ الفحص…", link: "/admin/whatsapp" });

  const [loadError, setLoadError] = useState<string | null>(null);
  const [retryTick, setRetryTick] = useState(0);

  // per-branch numbers (owner only — other roles see the generic state)
  useEffect(() => {
    whatsappApi.channels().then((rows) => {
      // 0055 (SETUP-07, the owner's decision): a branch counts as «متصل» only when every step works — for the reception
      // computer that is the program online and WhatsApp linked on it, not only a saved and enabled channel
      const working = (r: typeof rows[number]) => r.enabled && (r.status === "active" || r.status === "configured")
        && (r.mode !== "web_bridge" || (r.bridge_online && r.bridge_status === "connected"));
      const live = rows.filter(working).length;
      const waiting = rows.filter((r) => r.enabled && !working(r) && r.status !== "error").length;
      const broken = rows.filter((r) => r.status === "error").length;
      const allLive = rows.length > 0 && live === rows.filter((r) => r.enabled).length && live > 0;
      setWa({ name: "واتساب الفروع (WhatsApp Business)", link: "/admin/whatsapp",
        status: broken ? "error" : allLive && !waiting ? "connected" : "awaiting",
        description: `${live} من ${COUNT.branch(rows.length)} يعمل الآن للنزلاء${waiting ? ` — ${waiting} بانتظار الربط (كمبيوتر الاستقبال غير متصل أو واتساب غير مربوط)` : ""}${broken ? ` — ${broken} بخطأ اتصال` : ""}` });
    }).catch(() => setWa({ name: "واتساب الفروع (WhatsApp Business)", link: "/admin/whatsapp", status: "awaiting", description: "يضبطه المالك لكل فرع" }));
  }, []);

  useEffect(() => {
    setLoadError(null);
    (async () => {
      // each probe settles on its own: a rejection or an empty answer from one must not freeze the cards on «checking»
      const { settings, health } = await settleProbes(
        Promise.resolve(supabase.from("ai_settings").select("enabled, provider, model").maybeSingle()).then((r) => ({ data: r.data, error: r.error ? { message: r.error.message } : null as { message: string } | null })),
        aiHealth(),
        (e: unknown) => ({ data: null, error: { message: e instanceof Error ? e.message : "fetch failed" } }),
        { configured: true, ok: false, error: "لا استجابة من فحص المزود" } as Awaited<ReturnType<typeof aiHealth>>,
      );
      if (settings.error) setLoadError("تعذّر تحميل حالة التكاملات. تحقق من الاتصال ثم أعد المحاولة.");
      setDb({ name: "قاعدة البيانات (Supabase)", status: settings.error && /fetch|network/i.test(settings.error.message) ? "error" : "connected", description: isDemo ? "نسخة تجريبية: قاعدة بيانات محاكاة داخل المتصفح، وليست متصلة بخادم حقيقي" : "قاعدة البيانات والمصادقة وRealtime" });
      const s = settings.data as { enabled: boolean; provider: string; model: string } | null;
      const base = { name: "مزود الذكاء الاصطناعي (Gemini)", link: "/admin/ai-settings" };
      if (!s || !s.enabled || s.provider === "none") setAi({ ...base, status: "disabled", description: "معطّل من الإعدادات — يعمل المسار الحواري التقليدي" });
      else if (!health.configured) setAi({ ...base, status: "awaiting", description: "مفعّل لكن مفتاح GEMINI_API_KEY غير مضبوط على الخادم" });
      else {
        const hint = providerErrorHint(health.error);
        const freeTier = [health.error, ...(health.checked ?? []).map((c) => c.error)].some(isFreeTierError) ? " — المفتاح على الخطة المجانية لدى Google (حدود منخفضة)" : "";
        if (!health.ok) setAi({ ...base, status: "error", description: `فشل الاتصال: ${hint ?? health.error ?? "غير معروف"}${freeTier}` });
        else {
          const viaFallback = health.primary && health.model && health.model !== health.primary;
          setAi({ ...base, status: "connected", description: `متصل — ${health.model ?? s.model}${typeof health.latency_ms === "number" ? ` · ${health.latency_ms} ms` : ""}${viaFallback ? ` (احتياطي؛ ${health.primary} لا يجيب حاليًا${hint ? `: ${hint}` : ""})` : ""}${freeTier}` });
        }
      }
    })().catch(() => {
      // last resort: any card still on «checking» becomes a retryable error (the retry button re-runs this probe)
      setLoadError("تعذّر فحص التكاملات. تحقق من الاتصال ثم أعد المحاولة.");
      setDb((d) => (d.status === "checking" ? { ...d, status: "error", description: "تعذّر الفحص" } : d));
      setAi((a) => (a.status === "checking" ? { ...a, status: "error", description: "تعذّر الفحص" } : a));
    });
  }, [retryTick]);

  const integrations = [db, ai, wa, ...STATIC];

  return (
    <div>
      <SectionTitle title="التكاملات" subtitle="حالة الربط مع الخدمات الخارجية" />
      {loadError && <div className="mb-4 flex flex-wrap items-center gap-3"><ErrorBanner message={loadError} /><button type="button" className="btn-outline text-sm" onClick={() => setRetryTick((t) => t + 1)}>إعادة المحاولة</button></div>}
      <div className="space-y-3">
        {integrations.map((i) => (
          <Card key={i.name} className="flex items-center justify-between">
            <div className="flex items-center gap-3">
              <Plug className="h-5 w-5 text-ink-400" />
              <div>
                <p className="text-sm font-semibold text-ink-800">{i.link ? <Link to={i.link} className="hover:text-brand-600 hover:underline">{i.name}</Link> : i.name}</p>
                <p className="text-xs text-ink-400">{i.description}</p>
              </div>
            </div>
            {i.status === "checking" && <Spinner className="h-4 w-4" />}
            {i.status === "connected" && <Badge className="bg-success-500/10 text-success-600"><Check className="h-3 w-3" /> {isDemo && i.name.includes("Supabase") ? "محاكاة (غير متصل بخادم)" : "متصل"}</Badge>}
            {i.status === "awaiting" && <Badge className="bg-warning-500/10 text-warning-700"><Clock className="h-3 w-3" /> بانتظار الاعتماد</Badge>}
            {i.status === "disabled" && <Badge className="bg-ink-100 text-ink-500"><AlertCircle className="h-3 w-3" /> معطّل</Badge>}
            {i.status === "error" && <Badge className="bg-danger-500/10 text-danger-600"><XCircle className="h-3 w-3" /> خطأ</Badge>}
            {i.status === "future" && <Badge className="bg-ink-100 text-ink-400"><AlertCircle className="h-3 w-3" /> مستقبلي</Badge>}
          </Card>
        ))}
      </div>
    </div>
  );
}
