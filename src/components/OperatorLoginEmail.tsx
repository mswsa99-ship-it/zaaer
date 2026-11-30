import { useCallback, useEffect, useRef, useState } from "react";
import { supabase } from "../lib/supabase";
import { operatorHotel as getOperatorHotel } from "../lib/operatorEntry";
import { validEmail } from "../lib/validation";

interface Pending { profile_email: string; auth_email: string | null; in_sync: boolean; initiated_by: string | null; since: string | null; repair_scope: "none" | "force_required" }
const ERR: Record<string, string> = {
  auth_not_updated: "تعذّر تحديث بريد الدخول. البريد في الملف صحيح ويمكن إعادة المحاولة بزر الإصلاح.",
  auth_not_in_sync: "بريد الدخول لا يطابق الملف بعد. استخدم زر الإصلاح.",
  not_an_operator_change_use_force: "بريد الدخول تغيّر من خارج المنصة. الإصلاح الإجباري يستبدله ببريد الملف ويُسجَّل.",
  duplicate_email: "هذا البريد مستخدم لحساب آخر.",
};
/** Platform operator only (inside an entered hotel): changes a staff member's login e-mail, shows whether the login matches the
 *  profile, and repairs a mismatch. The profile e-mail is the truth; the login only ever moves to it. Audited by the server. */
export function OperatorLoginEmail({ staffId, email, onProfileEmail }: { staffId: string; email: string; onProfileEmail?: (email: string) => void }) {
  const cb = useRef(onProfileEmail); cb.current = onProfileEmail;
  const [p, setP] = useState<Pending | null>(null);
  const [next, setNext] = useState("");
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<string | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const [confirming, setConfirming] = useState(false);
  const load = useCallback(async () => {
    const r = await supabase.rpc("fn_platform_staff_email_pending", { p_staff: staffId });
    if (!r.error && r.data) { const d = r.data as Pending; setP(d); cb.current?.(d.profile_email); } else setErr("تعذّرت قراءة حالة بريد الدخول.");
  }, [staffId]);
  useEffect(() => { if (getOperatorHotel()) void load(); }, [load, email]);
  // the confirmation names two addresses: any change of either one drops it, so a confirm always matches what is displayed
  const shown = p ? `${p.auth_email ?? ""}|${p.profile_email}` : "";
  useEffect(() => { setConfirming(false); }, [shown]);
  if (!getOperatorHotel()) return null;
  async function call(body: Record<string, unknown>, ok: string) {
    setBusy(true); setErr(null); setMsg(null);
    const r = await supabase.functions.invoke("operator-set-login-email", { body: { staff_id: staffId, ...body } });
    setBusy(false);
    let code = "failed";
    if (r.error) { try { const j = await (r.error as { context?: Response }).context?.json(); code = String(j?.error ?? j?.code ?? "failed"); } catch { /* keep failed */ } }
    else if (r.data && (r.data as { error?: string }).error) code = String((r.data as { error: string }).error);
    else { setMsg(ok); setNext(""); setConfirming(false); await load(); return; }
    setErr(ERR[code] ?? "تعذّر تنفيذ العملية.");
    await load();
  }
  return (
    <div className="rounded-lg border border-rai-border p-3 text-xs space-y-2" data-testid="operator-login-email">
      <p className="font-medium">بريد الدخول (مشغّل المنصة، يُسجَّل)</p>
      {p && (
        <p data-testid="login-email-state" data-in-sync={p.in_sync ? "1" : "0"} className={p.in_sync ? "text-rai-ink-muted" : "text-rai-danger"}>
          {p.in_sync ? "بريد الدخول يطابق الملف." : <>بريد الدخول لا يطابق الملف: <bdi dir="ltr">{p.auth_email ?? "—"}</bdi> مقابل <bdi dir="ltr">{p.profile_email}</bdi></>}
        </p>
      )}
      <div className="flex flex-wrap gap-2">
        <input className="input min-w-0 flex-1" dir="ltr" type="email" value={next} onChange={(e) => setNext(e.target.value)} placeholder="البريد الجديد" data-testid="operator-new-email" />
        <button type="button" className="btn-outline min-h-11" disabled={busy || !validEmail(next)} onClick={() => void call({ email: next.trim() }, "تم تغيير بريد الدخول وأُنهيت جلسات الموظف.")} data-testid="operator-email-change">تغيير</button>
      </div>
      {p && !p.in_sync && !confirming && (
        <button type="button" className="btn-outline min-h-11" disabled={busy} onClick={() => setConfirming(true)} data-testid="operator-email-repair">إصلاح بريد الدخول…</button>
      )}
      {p && !p.in_sync && confirming && (
        <div className="space-y-2" data-testid="operator-email-repair-confirm">
          <p>سيُستبدل بريد الدخول الحالي <bdi dir="ltr">{p.auth_email ?? "—"}</bdi> بالبريد في الملف <bdi dir="ltr">{p.profile_email}</bdi>. قد يكون الموظف غيّره بنفسه. يُسجَّل باسمك.</p>
          <div className="flex gap-2">
            <button type="button" className="btn-outline min-h-11" disabled={busy} onClick={() => void call({ repair: true, force: true }, "أُصلح بريد الدخول.")} data-testid="operator-email-repair-force">استبدال بريد الدخول</button>
            <button type="button" className="btn-ghost min-h-11" disabled={busy} onClick={() => setConfirming(false)}>إلغاء</button>
          </div>
        </div>
      )}
      {msg && <p className="text-rai-ink-muted">{msg}</p>}
      {err && <p className="text-rai-danger">{err}</p>}
    </div>
  );
}
