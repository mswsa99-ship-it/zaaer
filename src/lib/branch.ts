import { deleteSignalScope } from "./operatorEntry";
/**
 * Active-branch scope, shared by every screen through one React context (GAP01).
 *
 *  - Staff: the list is exactly what `fn_user_branch_ids` returns (SECURITY DEFINER; owner → all branches of the
 *    organisation, others → memberships). No memberships or a failed query → EMPTY list, no active branch, and the
 *    guard / BranchPicker show "لا يوجد فرع مخوّل لحسابك — تواصل مع المدير" instead of data (GAP02, fail closed).
 *  - Guest screens (no session): VITE_DEFAULT_BRANCH_ID or the first active branch (branches are publicly readable:
 *    name, times and the tax setting that prices are quoted against).
 *  - The selection is persisted per user (localStorage key scoped by the signed-in user id) and changing it
 *    re-renders every consumer of `useBranch()`, so each page's branch-keyed effects refetch. Out-of-order
 *    responses are dropped with a request token.
 */
import { onOperatorContextChange, operatorHotel } from "./operatorEntry";
import { useLocation } from "react-router-dom";
import { createContext, createElement, useCallback, useContext, useEffect, useMemo, useRef, useState, type ReactNode } from "react";
import { guestScopeKey, currentGuestScope } from "./guestScope";
import { supabase } from "./supabase";
import { useAuth } from "./auth";
import { resyncOnSubscribed } from "./realtimeResync";

export interface BranchLite { id: string; name_ar: string; name_en?: string | null; check_in_time?: string; check_out_time?: string; tax_rate_bp?: number; prices_include_tax?: boolean; map_url?: string | null; booking_platform_url?: string | null; default_language?: "ar" | "en" }

/** What a quoted price means for tax (decision 68): nothing to say at zero tax, otherwise before or including it. */
export function priceTaxNote(b: BranchLite | null | undefined): string | null {
  if (!b || !b.tax_rate_bp) return null;
  return b.prices_include_tax ? "شامل الضريبة" : "قبل الضريبة";
}

export const NO_BRANCH_MESSAGE = "لا يوجد فرع مخوّل لحسابك — تواصل مع مالك المنشأة";

const DEFAULT_BRANCH = (import.meta.env.VITE_DEFAULT_BRANCH_ID as string | undefined) ?? null;
const BRANCH_COLUMNS = "id, name_ar, name_en, check_in_time, check_out_time, tax_rate_bp, prices_include_tax, map_url, booking_platform_url, default_language";

interface BranchContextValue {
  branches: BranchLite[];
  /** True until the list for the current principal (staff user or guest) has been resolved. */
  loading: boolean;
  /** Message when the authorised-branch query failed (the list is empty in that case). */
  error: string | null;
  branchId: string | null;
  branch: BranchLite | null;
  setBranchId: (id: string) => void;
  /** Owner only (and only with two or more branches): the «جميع الفروع» choice is available. */
  canAll: boolean;
  /** «جميع الفروع» is selected. Only screens that opt in (BranchPicker allowAll + a merging query) read every branch; any other screen keeps using `branchId`, the last single branch. */
  allBranches: boolean;
  setAllBranches: (on: boolean) => void;
  /** Re-run the authorised-branch query (e.g. after the manager fixed the memberships). */
  reload: () => void;
}

const BranchContext = createContext<BranchContextValue | undefined>(undefined);
const EMPTY: BranchLite[] = [];

// ---------------------------------------------------------------------------
// persistence (per user; best effort — storage may be unavailable)
// ---------------------------------------------------------------------------
const storageKey = (scope: string) => `zaaer.branch.${scope}`;
function readStored(scope: string | null): string | null {
  if (!scope) return null;
  try { return (scope.startsWith("guest:") ? sessionStorage : localStorage).getItem(storageKey(scope)); } catch { return null; }
}
const allKey = (scope: string) => `zaaer.branch.all.${scope}`;
function readAll(scope: string | null): boolean {
  if (!scope || scope.startsWith("guest:")) return false;
  try { return localStorage.getItem(allKey(scope)) === "1"; } catch { return false; }
}
function writeAll(scope: string | null, on: boolean) {
  if (!scope || scope.startsWith("guest:")) return;
  try { localStorage.setItem(allKey(scope), on ? "1" : "0"); } catch { /* ignore */ }
}
function writeStored(scope: string | null, id: string) {
  if (!scope) return;
  try { (scope.startsWith("guest:") ? sessionStorage : localStorage).setItem(storageKey(scope), id); } catch { /* ignore */ }
}

// ---------------------------------------------------------------------------
// data
// ---------------------------------------------------------------------------
type Loaded = { branches: BranchLite[]; error: string | null };

async function loadGuestBranches(): Promise<Loaded> {
  const { data, error } = await supabase.rpc("fn_guest_branches");
  if (error) return { branches: [], error: error.message };
  return { branches: (data as BranchLite[]) ?? [], error: null };
}

/** Staff: only branches the server says this user may act on. Empty or failed → empty (never the public list). */
async function loadStaffBranches(): Promise<Loaded> {
  const { data: ids, error } = await supabase.rpc("fn_user_branch_ids");
  if (error) return { branches: [], error: error.message };
  const allowed = new Set(
    (Array.isArray(ids) ? (ids as Array<{ fn_user_branch_ids: string } | string>) : [])
      .map((x) => (typeof x === "string" ? x : x?.fn_user_branch_ids))
      .filter((x): x is string => typeof x === "string" && x.length > 0)
  );
  if (allowed.size === 0) return { branches: [], error: null };
  // 7.2 (O5): archived_at too, so the picker never depends on archive always implying is_active=false
  const { data, error: e2 } = await supabase.from("branches").select(BRANCH_COLUMNS).eq("is_active", true).is("archived_at", null).order("created_at");
  if (e2) return { branches: [], error: e2.message };
  return { branches: ((data as BranchLite[]) ?? []).filter((b) => allowed.has(b.id)), error: null };
}

// ---------------------------------------------------------------------------
// provider
// ---------------------------------------------------------------------------
export function BranchProvider({ children }: { children: ReactNode }) {
  useLocation(); // Re-evaluate guest/staff scope on an in-app route change.
  const { session, loading: authLoading, profile } = useAuth();
  const userId = currentGuestScope().guest ? null : session?.user?.id ?? null;
  // Persistence scope: the signed-in user (1:1 with the staff profile) or the shared guest scope.
  // An operator inside a hotel gets that hotel's own scope: its branch list, stored branch and all-branches flag never carry over from another hotel.
  const [, setCtxTick] = useState(0);
  useEffect(() => onOperatorContextChange(() => setCtxTick((t) => t + 1)), []);
  const opHotel = userId ? operatorHotel() : null;
  const scope = authLoading ? null : userId ? (opHotel ? userId + "@" + opHotel : userId) : "guest:" + guestScopeKey();

  const [state, setState] = useState<{ scope: string | null; branches: BranchLite[]; loading: boolean; error: string | null }>({ scope: null, branches: [], loading: true, error: null });
  const [override, setOverride] = useState<{ scope: string; id: string } | null>(null);
  const reqRef = useRef(0);
  const [reloadTick, setReloadTick] = useState(0);

  useEffect(() => {
    if (!scope) return;
    const token = ++reqRef.current;
    // a refresh of a scope already on screen (a branch changed, a signal, reconnect) keeps the page: only a new scope shows the loading state,
    // so an open form or dialog is not unmounted by someone else's change
    setState((s) => (s.scope === scope ? { ...s, error: null } : { ...s, loading: true, error: null }));
    (userId ? loadStaffBranches() : loadGuestBranches()).then((r) => {
      if (token !== reqRef.current) return; // a newer request (sign-in/out, reload) superseded this one
      setState({ scope, branches: r.branches, loading: false, error: r.error });
    });
  }, [scope, userId, reloadTick]);

  useEffect(() => {
    if (!userId) return;
    const ch=supabase.channel("branches-rt")
      .on("postgres_changes",{event:"INSERT",schema:"public",table:"realtime_deletes",...deleteSignalScope("branches")},()=>setReloadTick(n=>n+1)).subscribe(resyncOnSubscribed(()=>setReloadTick(n=>n+1)));
    return ()=>{supabase.removeChannel(ch);};
  },[userId,opHotel]);

  const branches = state.scope === scope ? state.branches : EMPTY;
  const loading = !scope || state.scope !== scope || state.loading;
  const error = state.scope === scope ? state.error : null;

  const stored = useMemo(() => readStored(scope), [scope]);
  const chosen = override && override.scope === scope ? override.id : stored;
  const branch = useMemo(() => {
    if (branches.length === 0) return null;
    return branches.find((b) => b.id === chosen) ?? branches.find((b) => b.id === DEFAULT_BRANCH) ?? branches[0];
  }, [branches, chosen]);

  const [allOn, setAllOn] = useState<{ scope: string | null; on: boolean }>({ scope: null, on: false });
  const storedAll = useMemo(() => readAll(scope), [scope]);
  const allSelected = allOn.scope === scope ? allOn.on : storedAll;
  // Owner-only: other roles (and guests) never get the choice, whatever is stored.
  const canAll = !!userId && profile?.role === "owner" && branches.length > 1;
  const allBranches = canAll && allSelected;
  const setAllBranches = useCallback((on: boolean) => {
    if (!scope) return;
    setAllOn({ scope, on });
    writeAll(scope, on);
  }, [scope]);

  const setBranchId = useCallback((id: string) => {
    if (!scope) return;
    setOverride({ scope, id });
    writeStored(scope, id);
    setAllOn({ scope, on: false });
    writeAll(scope, false);
  }, [scope]);
  const reload = useCallback(() => setReloadTick((t) => t + 1), []);

  const value = useMemo<BranchContextValue>(() => ({ branches, loading, error, branchId: branch?.id ?? null, branch, setBranchId, canAll, allBranches, setAllBranches, reload }), [branches, loading, error, branch, setBranchId, canAll, allBranches, setAllBranches, reload]);
  return createElement(BranchContext.Provider, { value }, children);
}

function useBranchContext(): BranchContextValue {
  const ctx = useContext(BranchContext);
  if (!ctx) throw new Error("useBranch must be used within BranchProvider");
  return ctx;
}

/** Authorised branches of the current principal (never the public list for a signed-in user). */
export function useBranches() {
  const { branches, loading, error } = useBranchContext();
  return { branches, loading, error };
}

/** The active branch shared by the whole app; `setBranchId` switches it for every open list/request/form. */
export function useBranch() {
  return useBranchContext();
}
