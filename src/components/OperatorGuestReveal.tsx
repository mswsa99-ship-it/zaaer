import { useState } from "react";
import { supabase } from "../lib/supabase";
import { operatorHotel as getOperatorHotel } from "../lib/operatorEntry";

/** Platform operator only (inside an entered hotel): shows this guest's full identity number and phone. Audited by the server. */
export function OperatorGuestReveal({ guestId }: { guestId: string }) {
  const [data, setData] = useState<{ identity_number: string | null; phone: string | null } | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  if (!getOperatorHotel()) return null;
  async function reveal() {
    setBusy(true); setError(null);
    const r = await supabase.rpc("fn_platform_reveal_guest", { p_guest: guestId });
    setBusy(false);
    if (r.error) { setError("تعذّر كشف البيانات."); return; }
    setData(r.data as { identity_number: string | null; phone: string | null });
  }
  return (
    <div className="mt-1 text-xs" data-testid="operator-reveal">
      {data ? (
        <p dir="ltr" className="text-left">هوية: {data.identity_number ?? "—"} · جوال: {data.phone ?? "—"}</p>
      ) : (
        <button type="button" className="btn-outline min-h-11" disabled={busy} onClick={() => void reveal()}>كشف الهوية والجوال (مشغّل المنصة، يُسجَّل)</button>
      )}
      {error && <span className="text-rai-danger"> {error}</span>}
    </div>
  );
}
