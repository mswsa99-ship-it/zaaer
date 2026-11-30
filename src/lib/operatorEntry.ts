/** Operator hotel entry (0167). The x-operator-hotel header is a selector only: the database accepts it from an active platform operator, nothing else.
 *  The client sends it only after an explicit entry (fn_operator_enter succeeded for that hotel) and drops it on leave, sign-out and user change.
 *  A request that carries the header without an earlier entry call is not made by this client; direct header-only calls are not logged as entries by the database. */
const KEY = "roomai.operatorEntry";
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
interface Entry { org: string; user: string; name?: string }
let seq = 0;
let entryNotice: { code: string; at: number } | null = null;
const NOTICE_FRESH_MS = 30_000;
/** A failed entry leaves a one-time notice: the page that asked may have been remounted by the profile reload, so it reads the notice on mount. */
export function takeEntryNotice(now = Date.now()): string | null { const n = entryNotice; entryNotice = null; return n && now - n.at <= NOTICE_FRESH_MS ? n.code : null; }
/** Only a page that mounts after the failure takes the notice; the instance that started the call never consumes it (it may already be unmounted by the profile reload). */
const changeListeners = new Set<() => void>();
/** Called whenever the hotel context changes (enter, switch, leave, sign-out): clients drop any hotel-scoped cache. */
export function onOperatorContextChange(fn: () => void): () => void { changeListeners.add(fn); return () => { changeListeners.delete(fn); }; }
function changed(): void { for (const f of changeListeners) { try { f(); } catch { /* a listener must not break the context change */ } } }
let current: Entry | null = null;

function store(): Storage | null { try { return typeof sessionStorage === "undefined" ? null : sessionStorage; } catch { return null; } }
function load(): Entry | null {
  if (current) return current;
  const raw = store()?.getItem(KEY);
  if (!raw) return null;
  try { const e = JSON.parse(raw) as Entry; if (UUID.test(e.org) && typeof e.user === "string" && e.user) { current = e; return e; } } catch { /* fall through */ }
  store()?.removeItem(KEY);
  return null;
}
export function operatorHotel(): string | null { return load()?.org ?? null; }
/** Header map for the fetch wrapper: empty unless an entry is recorded for the signed-in user. */
export function operatorHeaders(signedInUser: string | null): Record<string, string> {
  const e = load();
  if (!e) return {};
  // A request with no readable user (anon key, token refresh, sign-out call) gets no header but does NOT end the entry.
  if (!signedInUser) return {};
  if (e.user !== signedInUser) { leaveOperatorHotel(); return {}; }
  return { "x-operator-hotel": e.org };
}
export function operatorHotelName(): string | null { return load()?.name ?? null; }
export function leaveOperatorHotel(): void { seq++; const had = current !== null || !!store()?.getItem(KEY); current = null; store()?.removeItem(KEY); if (had) changed(); }
type Rpc = (fn: string, args: Record<string, unknown>) => PromiseLike<{ data: unknown; error: { message: string } | null }>;
/** Enter a hotel: the entry is recorded by the database first; the header is set only when that call succeeded. */
export async function enterOperatorHotel(org: string, user: string, rpc: Rpc, name?: string): Promise<{ ok: boolean; error?: string }> {
  if (!UUID.test(org)) return { ok: false, error: "invalid_hotel" };
  // A switch starts from no hotel: a failed or superseded entry can never leave the previous one displayed.
  // The clear is silent here: the context-change notice (which gates the screens while the profile reloads) fires once, on the final outcome,
  // so the page that started the entry is not unmounted while its own call is in flight.
  entryNotice = null;
  const had = current !== null || !!store()?.getItem(KEY);
  seq++; current = null; store()?.removeItem(KEY);
  const mine = seq;
  if (had) await rpc("fn_operator_realtime_leave", { p_org: null });
  const { data, error } = await rpc("fn_operator_enter", { p_org: org });
  const ok = !error && !!data && (data as { ok?: boolean }).ok === true;
  if (mine !== seq) return { ok: false, error: "superseded" };   // a later entry, leave or sign-out happened while this call was in flight
  if (!ok) { entryNotice = { code: "enter_failed", at: Date.now() }; if (had) changed(); return { ok: false, error: error?.message ?? "enter_failed" }; }
  const rt=await rpc("fn_operator_realtime_enter",{p_org:org});
  if(rt.error || mine!==seq){ await rpc("fn_operator_realtime_leave",{p_org:org}); return {ok:false,error:rt.error?.message??"superseded"}; }
  current = { org: org.toLowerCase(), user, name };
  store()?.setItem(KEY, JSON.stringify(current));
  changed();
  return { ok: true };
}
/** The signed-in user id from the request's own bearer token (the anon key has no user: no header is sent for it). */
export function bearerUser(authorization: string | null): string | null {
  const t = authorization?.match(/^Bearer\s+([\w-]+)\.([\w-]+)\.([\w-]+)$/i)?.[2];
  if (!t) return null;
  try { const sub = (JSON.parse(atob(t.replace(/-/g, "+").replace(/_/g, "/"))) as { sub?: unknown }).sub; return typeof sub === "string" && sub ? sub : null; } catch { return null; }
}

/** Route decision for a staff page: a platform operator who is not hotel staff and has no entry has no hotel here and goes to the platform page.
 *  `profile` must be the freshly loaded one: the auth provider reloads it (behind its loading gate) on every context change. */
/** A recheck that started inside one hotel context must not act after the context changed: same entry, same profile load, still signed in. */
export function recheckStillCurrent(snap: { org: string | null; token: number }, now: { org: string | null; token: number; signedIn: boolean }): boolean {
  return now.signedIn && snap.org === now.org && snap.token === now.token;
}
export function operatorNeedsPlatform(a: { platform: boolean; signedIn: boolean; identityError: boolean; isPlatformOperator: boolean; hasProfile: boolean; entry: string | null }): boolean {
  return !a.platform && a.signedIn && !a.identityError && a.isPlatformOperator && !a.hasProfile && !a.entry;
}

/** Recovered 0168 realtime scope, adapted to current per-user tab entry. */
export function realtimeScope(): { filter?: string } { const h=operatorHotel(); return h?{filter:`organization_id=eq.${h}`}:{ }; }
export function eventInOperatorHotel(row: {organization_id?:string}|null|undefined): boolean { const h=operatorHotel();return !h||!row?.organization_id||row.organization_id===h; }
export function deleteSignalScope(source:string): {filter:string} { const h=operatorHotel();return {filter:h?`organization_id=eq.${h}`:`source=eq.${source}`}; }
