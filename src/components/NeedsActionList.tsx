import { useAuth } from "../lib/auth";
import { guestChips, type GuestChipId } from "../lib/nav";
import { useReservations } from "../lib/hooks";
import { ReservationCardRow } from "./ReservationCard";
import { LoadingScreen, LoadErrorCard, EmptyState } from "./ui";
import { needsAction } from "../lib/guestOpenSets";
import { todayISO } from "../lib/utils";
import { CheckCircle2 } from "lucide-react";

/** The guest lists the person may open that count as «waiting on something» (the same set the guests page uses). */
export function useNeedsAllowed(): GuestChipId[] {
  const { profile, can, canFull, permissions } = useAuth();
  const chips = guestChips(profile?.role, { can, canFull, pageAccess: permissions.pageAccess });
  const allowed = chips.map((c) => c.id).filter((id) => id === "identity" || id === "arrivals" || id === "access" || id === "payments");
  return allowed.length > 0 && chips.length > 1 ? allowed : [];
}

/** «يحتاج إجراء»: every reservation that waits on something in the lists the person may open, once, with why. */
export function NeedsActionList({ allowed }: { allowed: GuestChipId[] }) {
  const { data, loading, error, reload } = useReservations();
  if (loading) return <LoadingScreen />;
  if (error && data.length === 0) return <LoadErrorCard message={error} onRetry={reload} />;
  const rows = needsAction(data, allowed, todayISO());
  if (rows.length === 0) return <EmptyState icon={<CheckCircle2 className="h-10 w-10" />} title="لا شيء ينتظر إجراءً" description="القوائم المتاحة لك خالية. متابعة الإقامات ومنصات تبقى في تبويباتها." />;
  return (
    <div className="space-y-3" data-testid="guest-needs">
      {rows.map(({ r, reasons }) => (
        <div key={r.id}><p className="mb-1 text-xs font-medium text-rai-ink-muted" data-testid="guest-needs-reasons">{reasons.join(" · ")}</p><ReservationCardRow r={r} /></div>
      ))}
    </div>
  );
}
