import { execFileSync } from "node:child_process";
const env = { ...process.env, PGHOST: process.env.PGHOST || "/tmp", PGPORT: process.env.PGPORT || "55433", PGUSER: process.env.PGUSER || "postgres" };
const DB = process.env.EDGE_TEST_DB || "edgeflow174";
const sql = (q) => execFileSync("psql", ["-d", DB, "-At", "-v", "ON_ERROR_STOP=1", "-c", q], { env, encoding: "utf8" }).trim();
const OP = "82000000-0000-0000-0000-000000000001", ORG = "00000000-0000-0000-0000-000000000001";
const hooks = { beforeAuthUpdate: null, afterAuthUpdate: null, failAuth: null };
const log = [];
class DbErr { constructor(m) { this.message = m; } }
function rpc(fn, args) {
  const names = Object.keys(args), vals = names.map((k) => "'" + String(args[k]).replace(/'/g, "''") + "'");
  const call = `select coalesce(to_jsonb(${fn}(${names.map((n, i) => `${n}=>${vals[i]}`).join(",")})),'null')::text`;
  const q = `begin; set local role authenticated; select set_config('request.jwt.claim.sub','${OP}',true), set_config('request.jwt.claims','{"sub":"${OP}","email":"operator@example.test"}',true); select set_config('request.headers','{"x-operator-hotel":"${ORG}"}',true); ${call}; commit;`;
  try {
    const out = execFileSync("psql", ["-d", DB, "-At", "-v", "ON_ERROR_STOP=1", "-c", q], { env, encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] });
    const lines = out.trim().split("\n").filter((l) => l.startsWith("{") || l === "null");
    return { data: JSON.parse(lines[lines.length - 1]), error: null };
  } catch (e) { const m = /ERROR:\s+(.*)/.exec(String(e.stderr))?.[1] ?? "failed"; return { data: null, error: new DbErr(m) }; }
}
globalThis.Deno = { env: { get: (k) => (k === "SUPABASE_URL" ? "http://x" : "k") }, serve: (h) => { globalThis.handler = h; } };
const fake = {
  createClient: (_u, key) => key === "SECRET"
    ? { auth: { admin: { updateUserById: async (id, a) => {
        log.push(`auth:${a.email}`);
        if (hooks.beforeAuthUpdate) await hooks.beforeAuthUpdate(a);
        if (hooks.failAuth) { const message = hooks.failAuth; hooks.failAuth = null; return { error: { message } }; }
        sql(`update auth.users set email='${a.email}' where id='${id}'`);
        if (hooks.afterAuthUpdate) await hooks.afterAuthUpdate(a);
        return { error: null }; } } } }
    : { rpc: async (fn, args) => { log.push(fn); return rpc(fn, args); } },
};
globalThis.__fake = fake;
await import("./bundle.mjs");
const call = async (email, staff = "c1000000-0000-0000-0000-000000000051") => {
  const r = await globalThis.handler(new Request("http://x", { method: "POST", headers: { authorization: "Bearer t", "x-operator-hotel": ORG, "content-type": "application/json" }, body: JSON.stringify({ staff_id: staff, email }) }));
  return r.json();
};
const S = "c1000000-0000-0000-0000-000000000051", AU = "d1000000-0000-0000-0000-000000000051";
const authEmail = () => sql(`select email from auth.users where id='${AU}'`);
const staffEmail = () => sql(`select email from staff_profiles where id='${S}'`);
const pending = () => sql(`select count(*) from platform_email_sync where staff_id='${S}' and state='open'`);
const audits = () => sql(`select count(*) from platform_events where action='operator.staff_email_changed' and details->>'staff_id'='${S}'`);
let fails = 0; const check = (n, ok) => { console.log((ok ? "PASS " : "FAIL ") + n); if (!ok) fails++; };
const reset = () => { hooks.beforeAuthUpdate = hooks.afterAuthUpdate = hooks.failAuth = null; hooks.failN = undefined; log.length = 0; };
const repair = async () => (await (await globalThis.handler(new Request("http://x", { method: "POST", headers: { authorization: "Bearer t", "x-operator-hotel": ORG, "content-type": "application/json" }, body: JSON.stringify({ staff_id: S, repair: true }) }))).json());
const repairForce = async () => (await (await globalThis.handler(new Request("http://x", { method: "POST", headers: { authorization: "Bearer t", "x-operator-hotel": ORG, "content-type": "application/json" }, body: JSON.stringify({ staff_id: S, repair: true, force: true }) }))).json());
const lateWrite = (e) => sql(`update auth.users set email='${e}' where id='${AU}'`); // an old worker's stale Auth write landing

// G1 happy path
reset(); let r = await call("one@test.local");
check("G1 happy path: ok and in sync, profile = Auth, record closed, one audit", r.ok === true && r.in_sync === true && await authEmail() === "one@test.local" && await staffEmail() === "one@test.local" && await pending() === "0" && await audits() === "1");
// G2 transient Auth failure: profile already moved, discoverable, one repair call finishes it
reset(); hooks.failAuth = "boom"; r = await call("two@test.local");
check("G2a Auth failure: reported not in sync, profile is the new truth, record kept", r.ok === false && r.in_sync === false && await staffEmail() === "two@test.local" && await authEmail() === "one@test.local" && await pending() === "1");
reset(); r = await repair();
check("G2b0 a plain repair never writes Auth, even for our own interrupted change (open record is not proof)", r.ok === false && r.error === "not_an_operator_change_use_force" && await authEmail() === "one@test.local");
reset(); r = await repairForce();
check("G2b forced repair moves Auth forward to the profile e-mail and closes the record", r.ok === true && await authEmail() === "two@test.local" && await pending() === "0" && await audits() === "2");
// G3 reviewer's I1: an old worker's late Auth write lands AFTER everything completed
reset(); lateWrite("one@test.local");
const p3 = rpc("fn_platform_staff_email_pending", { p_staff: S });
check("G3a the late write is visible as drift (no record needed)", p3.data?.in_sync === false && p3.data.profile_email === "two@test.local");
reset(); r = await repair();
check("G3b0 a plain repair never overwrites Auth, even with an old address (a member may have reverted)", r.ok === false && r.error === "not_an_operator_change_use_force" && await authEmail() === "one@test.local");
reset(); r = await repairForce();
check("G3b a forced repair brings Auth back to the profile e-mail; no extra audit; nothing reverted to an older address", r.ok === true && await authEmail() === "two@test.local" && await audits() === "2");
// G4 a stale write lands between the new worker's Auth write and its check: the loop notices and rewrites with the CURRENT profile e-mail
reset(); hooks.afterAuthUpdate = async (a) => { if (a.email === "four@test.local") { hooks.afterAuthUpdate = null; lateWrite("one@test.local"); } };
r = await call("four@test.local");
check("G4 stale write inside the flow is detected by the database comparison and repaired in the same request", r.ok === true && await authEmail() === "four@test.local" && await staffEmail() === "four@test.local" && await pending() === "0");
// G5 two changes racing: A paused after the database change, B completes, A resumes: Auth ends on B (the newest truth), never on A
reset(); let rb;
hooks.beforeAuthUpdate = async (a) => { if (a.email !== "five-a@test.local") return; hooks.beforeAuthUpdate = null; rb = await call("five-b@test.local"); };
r = await call("five-a@test.local");
check("G5 racing changes: Auth, profile agree on the newest change, record closed, both changes audited once", rb.ok === true && r.ok === true && await authEmail() === "five-b@test.local" && await staffEmail() === "five-b@test.local" && await pending() === "0" && await audits() === "5");
// G6 repeat of an applied change: no audit, no Auth write
reset(); r = await call("five-b@test.local");
check("G6 repeat of an applied change: ok, no new audit, no Auth write", r.ok === true && !log.some((x) => x.startsWith("auth:")) && await audits() === "5");
// G7 address already used by another Auth account: refused, nothing changed
sql(`insert into auth.users(id,email,email_confirmed_at) values('d1000000-0000-0000-0000-000000000099','taken@test.local',now())`);
reset(); r = await call("taken@test.local");
check("G7 duplicate in Auth refused, profile and Auth unchanged", r.ok === false && r.error === "duplicate_email" && await staffEmail() === "five-b@test.local" && await authEmail() === "five-b@test.local");
// G8 provenance: an Auth change with no recent operator change behind it (e.g. the member's own account action) is NOT rewritten by a plain repair; only an explicit force does it, audited
sql(`update platform_email_sync set closed_at=now()-interval '1 day' where staff_id='${S}'`);
sql(`update auth.users set email='own-change@test.local' where id='${AU}'`);
reset(); r = await repair();
check("G8a plain repair on an old/legit Auth change is refused and rewrites nothing", r.ok === false && r.error === "not_an_operator_change_use_force" && await authEmail() === "own-change@test.local");
const repairAuditBefore=sql(`select count(*) from platform_events where action='operator.staff_email_repair'`);
reset(); r = await (await globalThis.handler(new Request("http://x", { method: "POST", headers: { authorization: "Bearer t", "x-operator-hotel": ORG, "content-type": "application/json" }, body: JSON.stringify({ staff_id: S, repair: true, force: true }) }))).json();
check("G8b an explicit force repairs it and writes an attributed audit without raw addresses", r.ok === true && await authEmail() === await staffEmail() && sql(`select count(*) from platform_events where action='operator.staff_email_repair' and details->>'forced'='true'`) === String(Number(repairAuditBefore)+1));
// G9/G10 (reviewer D9, D10): no set-noop back door and no time window. A legitimate external change right after close is refused by repair and by repeating the current address
sql(`update auth.users set email='ext-fresh@test.local' where id='${AU}'`);
reset(); r = await call(await staffEmail());
check("G9 repeating the current profile address does not overwrite a foreign Auth address (refused, untouched, no repair audit)", r.ok === false && r.error === "not_an_operator_change_use_force" && await authEmail() === "ext-fresh@test.local" && sql(`select count(*) from platform_events where action='operator.staff_email_repair'`) === String(Number(repairAuditBefore)+1));
reset(); r = await repair();
check("G10 plain repair of a foreign address right after a closed change is refused (no time window)", r.ok === false && r.error === "not_an_operator_change_use_force" && await authEmail() === "ext-fresh@test.local");
check("G11 permanent platform audit contains no raw email fields",sql(`select count(*) from platform_events where action in ('operator.staff_email_changed','operator.staff_email_repair') and (details ?| array['old_email','new_email','auth_email_found','profile_email'])`) === "0");
sql(`update staff_profiles set role='owner' where id='${S}'`);
reset(); r = await call("owner-takeover@test.local");
check("G12 owner login set is refused before Auth mutation",r.ok===false && !log.some(x=>x.startsWith('auth:')) && await staffEmail()==="five-b@test.local");
reset(); r = await repairForce();
check("G13 owner forced repair is also refused",r.ok===false && !log.some(x=>x.startsWith('auth:')));
console.log(fails ? "FAILS=" + fails : "ALL PASS"); process.exit(fails ? 1 : 0);
