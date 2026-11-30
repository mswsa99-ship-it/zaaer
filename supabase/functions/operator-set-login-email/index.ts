/** Operator-scoped login email change. Profile-first, forward-only Auth synchronization.
 * Any later repair requires explicit force and an attributed audit row. Auth has no CAS;
 * drift after a late stale write remains visible in the operator UI until a forced repair. */
import { createClient } from "npm:@supabase/supabase-js@2.45.4";
import { projectKey } from "../_shared/keys.ts";

const CORS = { "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-operator-hotel", "Access-Control-Allow-Methods": "POST, OPTIONS" };
const json = (b: unknown, s = 200) => new Response(JSON.stringify(b), { status: s, headers: { ...CORS, "content-type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return json({ error: "method" }, 405);
  const auth = req.headers.get("authorization") ?? "";
  if (!auth.toLowerCase().startsWith("bearer ")) return json({ ok: false, error: "unauthorized" }, 401);
  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return json({ ok: false, error: "bad_json" }, 400); }
  const staffId = typeof body.staff_id === "string" && /^[0-9a-f-]{36}$/i.test(body.staff_id) ? body.staff_id : null;
  const email = typeof body.email === "string" ? body.email.trim().toLowerCase() : "";
  if (!staffId) return json({ ok: false, error: "staff_id" }, 400);
  const repair = body.repair === true;
  if (!repair && (!email || email.length > 254 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email))) return json({ ok: false, error: "email" }, 400);

  const url = Deno.env.get("SUPABASE_URL")!;
  const hdr = req.headers.get("x-operator-hotel");
  const user = createClient(url, projectKey("publishable"), { global: { headers: { Authorization: auth, ...(hdr ? { "x-operator-hotel": hdr } : {}) } }, auth: { persistSession: false } });
  const admin = createClient(url, projectKey("secret"), { auth: { persistSession: false } });
  const code = (m: string) => /FORBIDDEN/.test(m) ? "forbidden" : /NOT_FOUND/.test(m) ? "not_found" : /SELF_TARGET/.test(m) ? "self_target" : /NOT_OURS/.test(m) ? "not_an_operator_change_use_force" : /DUPLICATE/.test(m) ? "duplicate_email" : /VALIDATION/.test(m) ? "email" : "failed";

  // 1. The database value is the single truth. A change is made there first (profile e-mail, member's sessions, audit: one
  //    transaction). A repair (no e-mail given) changes nothing and only brings Auth onto the current profile e-mail.
  let authUserId: string | null;
  if (!repair) {
    const { data: s, error: se } = await user.rpc("fn_platform_staff_email_set", { p_staff: staffId, p_email: email });
    if (se) return json({ ok: false, error: code(se.message) }, /FORBIDDEN/.test(se.message) ? 403 : 200);
    authUserId = (s as { auth_user_id: string | null }).auth_user_id;
  } else {
    // Every repair outside the originating change request needs explicit force and is audited.
    const { error: rbe } = await user.rpc("fn_platform_staff_email_repair_begin", { p_staff: staffId, p_force: body.force === true });
    if (rbe) return json({ ok: false, error: /NOT_OURS/.test(rbe.message) ? "not_an_operator_change_use_force" : code(rbe.message) }, /FORBIDDEN/.test(rbe.message) ? 403 : 200);
    const { data: p, error: pe } = await user.rpc("fn_platform_staff_email_pending", { p_staff: staffId });
    if (pe) return json({ ok: false, error: code(pe.message) }, /FORBIDDEN/.test(pe.message) ? 403 : 200);
    authUserId = (p as { auth_user_id: string | null }).auth_user_id;
  }
  // 2. Auth only moves FORWARD to the profile e-mail read from the database at that moment, never back to an older address.
  //    After each write the database compares Auth with the profile; it closes the record only when they are equal, otherwise
  //    this repeats with the then-current profile e-mail (up to 4 times).
  for (let n = 0; n < 4; n++) {
    const { data: p, error: pe } = await user.rpc("fn_platform_staff_email_pending", { p_staff: staffId });
    if (pe) return json({ ok: false, error: code(pe.message) });
    const st = p as { profile_email: string; in_sync: boolean };
    if (!authUserId) { await user.rpc("fn_platform_staff_email_synced", { p_staff: staffId }); return json({ ok: true, in_sync: true }); }
    if (!st.in_sync) {
      const { error: ae } = await admin.auth.admin.updateUserById(authUserId, { email: st.profile_email, email_confirm: true });
      if (ae) return json({ ok: false, error: "auth_not_updated", in_sync: false, repair_with: { repair: true, force: true } });
    }
    const { data: y, error: ye } = await user.rpc("fn_platform_staff_email_synced", { p_staff: staffId });
    if (ye) return json({ ok: false, error: code(ye.message) });
    if ((y as { in_sync: boolean }).in_sync) return json({ ok: true, in_sync: true });
  }
  return json({ ok: false, error: "auth_not_in_sync", in_sync: false, repair_with: { repair: true, force: true } });
});
