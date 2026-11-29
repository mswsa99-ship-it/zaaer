import { useSearchParams } from "react-router-dom";
import { useAuth } from "../../lib/auth";
import { guestChips, type GuestChipId } from "../../lib/nav";
import IdentityVerification from "./IdentityVerification";
import Arrivals from "./Arrivals";
import AccessApprovals from "./AccessApprovals";
import StaffPayments from "./StaffPayments";
import StayFollowups from "./StayFollowups";
import PlatformCheck from "./PlatformCheck";
import { NeedsActionList } from "../../components/NeedsActionList";
import { chipClass } from "../../components/WindowedList";

const BODY: Record<GuestChipId, () => JSX.Element> = {
  identity: IdentityVerification, arrivals: Arrivals, access: AccessApprovals, payments: StaffPayments, followups: StayFollowups, platforms: PlatformCheck,
};

/**
 * «الضيوف» (host: /staff/arrivals): the guest pages as chips of one page. Each chip renders the old page unchanged (same queries, same
 * handled windows of 24/24/48 hours, same writes on the reservation page), and a chip shows only when the old route opens for the person.
 */
export default function StaffGuests() {
  const { profile, can, canFull, permissions } = useAuth();
  const [params, setParams] = useSearchParams();
  const chips = guestChips(profile?.role, { can, canFull, pageAccess: permissions.pageAccess });
  // the host route is «وصول اليوم»: with no chip chosen it is exactly the old page; a chip the person may not open falls back to it
  const needsAllowed = chips.map((c) => c.id).filter((id) => id === "identity" || id === "arrivals" || id === "access" || id === "payments");
  const showNeeds = needsAllowed.length > 0 && chips.length > 1;
  const wantsNeeds = showNeeds && params.get("chip") === "needs";
  const current = chips.find((c) => c.id === params.get("chip")) ?? chips.find((c) => c.id === "arrivals") ?? chips[0];
  if (!current) return <Arrivals />;
  const Body = BODY[current.id];
  return (
    <div>
      {chips.length > 1 && <div className="mb-4 flex flex-wrap gap-2" role="group" aria-label="قوائم الضيوف" data-testid="guest-chips">
        {showNeeds && <button type="button" aria-pressed={wantsNeeds} data-testid="guest-chip-needs" onClick={() => setParams({ chip: "needs" }, { replace: true })} className={chipClass(wantsNeeds)}>يحتاج إجراء</button>}
        {chips.map((c) => (
          <button key={c.id} type="button" aria-pressed={!wantsNeeds && c.id === current.id} data-testid={`guest-chip-${c.id}`} onClick={() => setParams({ chip: c.id }, { replace: true })}
            className={chipClass(!wantsNeeds && c.id === current.id)}>{c.label}</button>
        ))}
      </div>}
      {wantsNeeds ? <NeedsActionList allowed={needsAllowed} /> : <Body />}
    </div>
  );
}
