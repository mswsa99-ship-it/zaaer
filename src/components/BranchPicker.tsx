import { useBranch, NO_BRANCH_MESSAGE } from "../lib/branch";
import { useAuth } from "../lib/auth";
import { Building2, AlertTriangle } from "lucide-react";

export const ALL = "__all__";

/**
 * Branch scope selector shared by operational and admin screens. The selection lives in BranchProvider, so changing
 * it here refreshes every branch-scoped list/request/form on the open page (U02/G24). A signed-in user with no
 * authorised branch sees the fail-closed message instead of a picker (GAP02).
 */
export function BranchPicker({ className, allowAll = false }: { className?: string; allowAll?: boolean }) {
  const { branchId, branches, setBranchId, loading, canAll, allBranches, setAllBranches } = useBranch();
  const withAll = allowAll && canAll;
  const { session, profile } = useAuth();
  if (loading) return null;
  if (branches.length === 0) {
    if (!session) return null;
    return <span className={"inline-flex items-center gap-1.5 text-sm text-danger-600 " + (className ?? "")}><AlertTriangle className="h-4 w-4" /> {profile?.role === "owner" ? "لا يوجد فرع بعد: أضف فرعًا من إدارة الفروع" : NO_BRANCH_MESSAGE}</span>;
  }
  if (branches.length === 1) return <span className={"inline-flex items-center gap-1.5 text-sm text-ink-500 " + (className ?? "")}><Building2 className="h-4 w-4" /> {branches[0].name_ar}</span>;
  return (
    <label className={"inline-flex w-full max-w-full min-w-0 items-center gap-2 text-sm sm:w-auto " + (className ?? "")}>
      <Building2 className="h-4 w-4 shrink-0 text-ink-400" />
      <select value={withAll && allBranches ? ALL : branchId ?? ""} onChange={(e) => (e.target.value === ALL ? setAllBranches(true) : setBranchId(e.target.value))} className="input min-w-0 max-w-full flex-1 py-2.5 sm:w-auto sm:flex-none" aria-label="الفرع النشط">
        {branches.map((b) => <option key={b.id} value={b.id}>{b.name_ar}</option>)}
        {withAll && <option value={ALL}>جميع الفروع</option>}
      </select>
    </label>
  );
}
