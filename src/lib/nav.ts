import { canonicalPermissionPage } from "./permissionPageIds";
import type { IndividualPermissions } from "./individualPermissions";
/**
 * Single source of truth for which staff role may open which page (GAP08).
 *
 * The same table drives three things so they can never disagree:
 *   1. the route guard (`RequireRole`): `roles` = who may open the page;
 *   2. the navigation of both layouts: `navRoles` (defaults to `roles`) = who sees the link;
 *   3. whether a page needs an authorised branch (`scope: "branch"`, the default) or works at
 *      organisation level (`scope: "org"`, e.g. the branches page an owner uses to create the first branch).
 *
 * The server keeps enforcing every rule (RLS + SECURITY DEFINER RPCs); this is UX and defence in depth.
 */
import { matchPath } from "react-router-dom";
import type { LucideIcon } from "lucide-react";
import {
  LayoutDashboard, CalendarClock, BookCheck, UserCheck, CreditCard, KeyRound, DoorClosed, Sparkles, Wrench, Inbox,
  Building2, BedDouble, CalendarRange, Users, Wallet, UserCog, ShieldCheck, Link2, Bot, MessageCircle, FileText,
  BarChart3, ScrollText, Plug, Layers, Landmark, ListChecks, ConciergeBell, BookOpen, Trash2, MessagesSquare,
  Calculator, Vault, HandCoins, ClipboardList, Scale, Mail, BellRing, ClipboardCheck, Activity, Building, ShoppingBag, Package, Route } from "lucide-react";
import type { Role } from "./types";

export type StaffRole = Exclude<Role, "guest">;

/** PERM-06: the pages that show money follow the matrix (any money operation), not a fixed role list. */
const MONEY_CAPS = ["voucher.receipt", "voucher.refund", "deposit.refund", "deposit.apply", "pos.settle", "reports.finance"];

export const ALL_STAFF: readonly StaffRole[] = ["owner", "manager", "supervisor", "finance", "housekeeping"];
/** Roles that may see money (mirrors MONEY_ROLES on the server). */
export const MONEY_ROLES: readonly StaffRole[] = ["owner", "manager", "supervisor", "finance"];
export const ADMIN_ROLES: readonly StaffRole[] = ["owner", "manager"];
/** «الرموز» — key-box codes: the supervisor and housekeeping (who change them after each departure), and management. */
export const CODES_ROLES: readonly StaffRole[] = ["owner", "manager", "supervisor", "housekeeping"];
const ADMIN_FINANCE: readonly StaffRole[] = ["owner", "manager", "finance"];
const ADMIN_OPS: readonly StaffRole[] = ["owner", "manager", "supervisor", "finance"];

export interface NavPage {
  /** react-router pattern, e.g. "/staff/reservations/:id" */
  path: string;
  label: string;
  /** The label in the centre's own tab strip when the page label would repeat the centre's name (the strip sits under the menu entry of that name). */
  tabLabel?: string;
  icon: LucideIcon;
  area: "staff" | "admin";
  /** Who may open the route. */
  roles: readonly StaffRole[];
  /** Who sees the link in navigation (defaults to `roles`). A page can be reachable but not advertised. */
  navRoles?: readonly StaffRole[];
  /** Never shown in navigation (detail / create pages). */
  hidden?: boolean;
  /** "branch" (default): needs at least one authorised branch; "org": works without one. */
  scope?: "branch" | "org";
  /** Admin sidebar group title. */
  group?: string;
  /**
   * The operations of the permissions matrix the page serves (decision 71): when set, a person other than the owner may
   * open the page — and sees its link — when the matrix allows any of them (with `capFull`, without the cell's
   * condition). With the approved matrix this is exactly `roles` (tests/unit/nav.test.ts NV01).
   */
  cap?: readonly string[];
  capFull?: boolean;
  /** 6.2: the centre (with tabs) the page lives in; its link is not in the menu, the centre's is. */
  hub?: HubId;
}

/** 6.2 (U11): three centres with tabs replace 13 separate menu links — the staff menu goes from 22 items to 9 at most. */
export type HubId = "guest" | "finance" | "service" | "property";
export const HUBS: Record<HubId, { label: string; icon: LucideIcon }> = {
  guest: { label: "النزيل", icon: UserCheck },
  finance: { label: "المالية", icon: Wallet },
  service: { label: "خدمة الغرف", icon: Sparkles },
  // batch 3: the three existing pages that hold the property's own data; each keeps its own route and its own guard
  property: { label: "بيانات المنشأة", icon: Building2 },
};

export const PAGES: readonly NavPage[] = [
  // ---- staff (operations centre) — order = navigation order ----
  // B11 (note 12, decision 5): the units board comes first — the front desk's first page
  { path: "/staff/rooms", label: "لوحة الوحدات", icon: DoorClosed, area: "staff", roles: ALL_STAFF },
  { path: "/staff/dashboard", label: "لوحة العمليات", icon: LayoutDashboard, area: "staff", roles: ALL_STAFF },
  // 0074: the person's own account (password, devices); reached from their name in the menu, not listed
  { path: "/staff/account", label: "حسابي", icon: UserCog, area: "staff", roles: ALL_STAFF, scope: "org", hidden: true },
  // 6.15: the list of keyboard shortcuts; reached with «?» and from the account menu, not listed
  { path: "/staff/shortcuts", label: "اختصارات لوحة المفاتيح", icon: UserCog, area: "staff", roles: ALL_STAFF, scope: "org", hidden: true },
  { path: "/staff/arrivals", label: "وصول اليوم", icon: CalendarClock, hub: "guest", area: "staff", roles: ALL_STAFF, navRoles: MONEY_ROLES },
  { path: "/staff/reservations", label: "الحجوزات", icon: BookCheck, area: "staff", roles: ALL_STAFF, navRoles: MONEY_ROLES },
  { path: "/staff/reservations/new", label: "حجز جديد", icon: BookCheck, area: "staff", roles: ["owner", "manager", "supervisor"], hidden: true, cap: ["res.create"] },
  { path: "/staff/reservations/:id", label: "تفاصيل الحجز", icon: BookCheck, area: "staff", roles: ALL_STAFF, hidden: true },
  { path: "/staff/identity-verification", label: "مطابقة الهويات", icon: UserCheck, hub: "guest", area: "staff", roles: ["owner", "manager", "supervisor"], cap: ["identity.approve", "guest.enter"] },
  { path: "/staff/payments", label: "المدفوعات", icon: CreditCard, hub: "finance", area: "staff", roles: MONEY_ROLES, cap: ["voucher.receipt", "voucher.refund", "invoice.issue"] },
  // 0068 (W1): the guests' product orders — the payment at reception, then the voucher and the delivery task
  { path: "/staff/orders", label: "طلبات المنتجات", icon: ShoppingBag, hub: "finance", area: "staff", roles: MONEY_ROLES, cap: ["voucher.receipt"] },
  // 0070 (W3–W6): the guest's journey after the stay — departures, extensions held, the unit's check, the deposits, reviews, alerts
  { path: "/staff/journey", label: "رحلة الضيف", icon: Route, hub: "guest", area: "staff", roles: ["owner", "manager", "supervisor"] },
  // decision 13: the day's terminal total against the terminal vouchers (§16: owner, manager, supervisor, finance)
  // A2/A3 (0063): the closing of the day — the boxes counted against the system, the review, the edit window
  { path: "/staff/day-close", label: "إقفال اليوم", icon: Vault, hub: "finance", area: "staff", roles: MONEY_ROLES, cap: ["day.close", "day.close.approve"] },
  // A4 (0064): the expense vouchers and the ledger of the box and the bank account
  { path: "/staff/expenses", label: "المصروفات", icon: HandCoins, hub: "finance", area: "staff", roles: MONEY_ROLES, cap: ["expense.create", "expense.cancel", "ledger.view"] },
  { path: "/staff/ledger", label: "دفتر الحركة", icon: ClipboardList, hub: "finance", area: "staff", roles: MONEY_ROLES, cap: ["ledger.view"] },
  // A5 (0065): the double entry — trial balance, income statement, balance sheet, chart and statements, the month lock
  { path: "/staff/accounts", label: "الحسابات", icon: Scale, hub: "finance", area: "staff", roles: ["owner", "manager", "finance"], cap: ["accounts.view", "accounts.close_month"] },
  // A6/A7 (0066): the movements the bank's messages told, and (the owner) the messages as they arrived
  { path: "/staff/bank", label: "الحركات البنكية", icon: Landmark, hub: "finance", area: "staff", roles: ["owner", "manager", "finance"], cap: ["bank.view", "bank.manage"] },
  { path: "/staff/pos-settlement", label: "تسوية الشبكة", icon: Calculator, hub: "finance", area: "staff", roles: MONEY_ROLES, cap: ["pos.settle"] },
  { path: "/staff/access-approvals", label: "الوصول وتسليم الرمز", icon: KeyRound, hub: "guest", area: "staff", roles: ["owner", "manager", "supervisor"], cap: ["checkin", "code.deliver"] },
  // 0033: the day's follow-up (overdue nights, departures not closed, late departures) and the per-employee day (decision 5)
  { path: "/staff/followups", label: "متابعة الإقامات", icon: BellRing, hub: "guest", area: "staff", roles: MONEY_ROLES, cap: MONEY_CAPS },
  // decision 4: today's and tomorrow's platform arrivals, matched against the platform (the supervisor's daily list)
  { path: "/staff/platforms", label: "مطابقة المنصات", tabLabel: "منصات", icon: Link2, hub: "guest", area: "staff", roles: ["owner", "manager", "supervisor"] },
  { path: "/staff/day-summary", label: "ملخص اليوم", icon: ClipboardList, hub: "finance", area: "staff", roles: MONEY_ROLES, cap: MONEY_CAPS },
  { path: "/staff/housekeeping", label: "خدمة الغرف", tabLabel: "المهام والتنظيف", icon: Sparkles, hub: "service", area: "staff", roles: ALL_STAFF },
  { path: "/staff/codes", label: "الرموز", icon: KeyRound, hub: "service", area: "staff", roles: CODES_ROLES, cap: ["keybox.code"] },
  { path: "/staff/tickets", label: "البلاغات", icon: Wrench, hub: "service", area: "staff", roles: ALL_STAFF },
  { path: "/staff/inbox", label: "الوارد", icon: Inbox, hub: "guest", area: "staff", roles: ALL_STAFF, navRoles: MONEY_ROLES },

  // ---- admin — order within a group = navigation order ----
  { path: "/admin/dashboard", label: "لوحة الإدارة", icon: LayoutDashboard, area: "admin", group: "نظرة عامة", roles: ADMIN_ROLES },

  { path: "/admin/organization", label: "المنشأة", icon: Building, area: "admin", group: "المنشآت", roles: ["owner"], scope: "org" },
  { path: "/admin/branches", label: "الفروع", icon: Building2, area: "admin", hub: "property", group: "المنشآت", roles: ADMIN_ROLES, scope: "org", cap: ["branch.settings"] },
  { path: "/admin/structure", label: "البلوكات والطوابق", icon: Layers, area: "admin", group: "المنشآت", roles: ADMIN_ROLES, cap: ["definitions"] },
  { path: "/admin/room-categories", label: "أنواع الوحدات", icon: BedDouble, area: "admin", group: "المنشآت", roles: ADMIN_ROLES, cap: ["definitions"] },
  { path: "/admin/rooms", label: "الوحدات", icon: DoorClosed, area: "admin", group: "المنشآت", roles: ADMIN_ROLES, cap: ["definitions"] },
  { path: "/admin/facilities", label: "المرافق", icon: Landmark, area: "admin", group: "المنشآت", roles: ADMIN_ROLES, cap: ["definitions"] },
  { path: "/admin/task-types", label: "أنواع المهام", icon: ListChecks, area: "admin", group: "المنشآت", roles: ADMIN_ROLES, cap: ["definitions"] },
  { path: "/admin/services", label: "الخدمات", icon: ConciergeBell, area: "admin", group: "المنشآت", roles: ADMIN_ROLES, cap: ["definitions"] },
  { path: "/admin/products", label: "المنتجات", icon: Package, area: "admin", group: "المنشآت", roles: ADMIN_ROLES, scope: "org", cap: ["definitions"] },
  // decision 33: one price calendar; «التوفر» and «قواعد الكشف» are hidden, their data kept and their pages still reachable
  { path: "/admin/rates", label: "تقويم الأسعار", icon: CalendarRange, area: "admin", group: "المنشآت", roles: ADMIN_ROLES, cap: ["rates"] },
  { path: "/admin/availability", label: "التوفر", icon: CalendarRange, area: "admin", group: "المنشآت", roles: ADMIN_ROLES, hidden: true },
  { path: "/admin/availability-rules", label: "قواعد الكشف", icon: CalendarRange, area: "admin", group: "المنشآت", roles: ADMIN_ROLES, hidden: true },

  { path: "/admin/reservations", label: "الحجوزات", icon: BookCheck, area: "admin", group: "العمليات", roles: ADMIN_OPS },
  // decisions 2 and 21: guest profiles with search, ratings and bans (owner, manager, supervisor)
  { path: "/admin/guests", label: "النزلاء", icon: Users, area: "admin", group: "العمليات", roles: ["owner", "manager", "supervisor"] },
  { path: "/admin/guests/:id", label: "ملف النزيل", icon: Users, area: "admin", roles: ["owner", "manager", "supervisor"], hidden: true },

  { path: "/admin/finance", label: "المالية", icon: Wallet, area: "admin", group: "العمليات", roles: ADMIN_FINANCE },
  // decision 24: platform-collected payments matched to the platform's bank deposit (§16: owner, manager, finance)
  { path: "/admin/platform-payouts", label: "إيداعات المنصات", icon: HandCoins, area: "admin", group: "العمليات", roles: ADMIN_FINANCE, cap: ["platform.payouts"] },
  // decision 25: each branch's cash boxes and bank accounts (§16: owner, manager)
  { path: "/admin/cash-accounts", label: "الصناديق والحسابات", icon: Vault, area: "admin", group: "العمليات", roles: ADMIN_ROLES, cap: ["cash_accounts"] },
  { path: "/admin/bank-mail", label: "بريد البنك", icon: Mail, area: "admin", group: "العمليات", roles: ["owner"], scope: "org", cap: ["bank.manage"] },
  // the key boxes moved to the one screen «الرموز» (/staff/codes); the old address still leads there
  { path: "/admin/keyboxes", label: "الرموز", icon: KeyRound, area: "admin", roles: CODES_ROLES, hidden: true },

  { path: "/admin/staff", label: "الموظفون", icon: UserCog, area: "admin", group: "الإدارة", roles: ADMIN_ROLES, scope: "org", cap: ["staff.manage", "staff.force_logout"] },
  // decision 71: the owner edits the approved matrix (the server: fn_permissions_matrix, fn_admin_set_permissions)
  { path: "/admin/roles", label: "مصفوفة الصلاحيات", icon: ShieldCheck, area: "admin", group: "الإدارة", roles: ["owner"], scope: "org", cap: ["admin.permissions"] },
  { path: "/admin/booking-sources", label: "منصات الحجز", icon: Link2, area: "admin", group: "الإدارة", roles: ADMIN_ROLES, scope: "org", cap: ["definitions"] },
  // 0070–0071: the journey's numbers per branch, the responsible and the fallback, the alert rules, the units' photos
  { path: "/admin/journey", label: "رحلة الضيف", icon: Route, area: "admin", group: "الإدارة", roles: ADMIN_ROLES, cap: ["branch.settings"] },

  { path: "/admin/finance-controls", label: "الضبط المالي", icon: ShieldCheck, area: "admin", group: "الإدارة", roles: ["owner"], scope: "org" },
  { path: "/admin/ai-settings", label: "إعدادات الذكاء الاصطناعي", icon: Bot, area: "admin", group: "التكاملات", roles: ADMIN_ROLES, scope: "org" },
  { path: "/admin/whatsapp", label: "واتساب الفروع", icon: MessageCircle, area: "admin", group: "التكاملات", roles: ["owner"], scope: "org", cap: ["security"] },
  { path: "/admin/assistant", label: "تجربة المساعد", icon: MessagesSquare, area: "admin", group: "التكاملات", roles: ["owner", "manager", "supervisor"] },
  { path: "/admin/payment-providers", label: "مزودو الدفع", icon: CreditCard, area: "admin", group: "التكاملات", roles: ADMIN_ROLES, scope: "org" },
  { path: "/admin/integrations", label: "التكاملات", icon: Plug, area: "admin", group: "التكاملات", roles: ADMIN_ROLES, scope: "org" },

  { path: "/admin/knowledge", label: "قاعدة المعرفة", icon: BookOpen, area: "admin", hub: "property", group: "الحوكمة", roles: ["owner", "manager", "supervisor"], cap: ["knowledge"] },
  { path: "/admin/policies", label: "السياسات", icon: FileText, area: "admin", hub: "property", group: "الحوكمة", roles: ["owner", "manager", "supervisor"] },
  { path: "/admin/reports", label: "التقارير", icon: BarChart3, area: "admin", group: "الحوكمة", roles: ADMIN_FINANCE, cap: ["reports.finance"], capFull: true },
  // decision 14 (10.3): the log is read through fn_audit_list — the owner, the manager and the supervisor (security rows for the owner alone)
  { path: "/admin/audit-logs", label: "سجل الإجراءات", icon: ScrollText, area: "admin", group: "الحوكمة", roles: ["owner", "manager", "supervisor"], cap: ["audit.log"] },
  // decision 55: «استعمال القدرات» from the audit log, for the owner
  { path: "/admin/usage", label: "استعمال القدرات", icon: Activity, area: "admin", group: "الحوكمة", roles: ["owner"], scope: "org", cap: ["reports.identities_usage"] },
  // §16: corrections, invoice edits and cancellations, and what the monitors find (decision 54) wait for the owner alone
  { path: "/admin/review", label: "بحاجة لمراجعة وتدقيق", tabLabel: "المراجعة", icon: ClipboardCheck, area: "admin", hub: "finance", group: "الحوكمة", roles: ["owner"], scope: "org", cap: ["review.list"] },
  { path: "/admin/backups", label: "النسخ الاحتياطي", icon: ShieldCheck, area: "admin", group: "الحوكمة", roles: ["owner"], scope: "org", cap: ["security"] },
  { path: "/admin/data-purge", label: "تفريغ البيانات", icon: Trash2, area: "admin", group: "الحوكمة", roles: ["owner"], scope: "org", cap: ["security"] },
];

const ADMIN_GROUP_ORDER = ["نظرة عامة", "المنشآت", "العمليات", "الإدارة", "التكاملات", "الحوكمة"];

/** The table entry for a concrete pathname (most specific pattern wins), or undefined for an unknown route. */
export function pageFor(pathname: string): NavPage | undefined {
  const hits = PAGES.filter((p) => matchPath({ path: p.path, end: true }, pathname));
  if (hits.length === 0) return undefined;
  return hits.sort((a, b) => countParams(a.path) - countParams(b.path))[0];
}
const countParams = (pattern: string) => pattern.split("/").filter((s) => s.startsWith(":")).length;

const includes = (list: readonly StaffRole[], role: string | null | undefined) => !!role && (list as readonly string[]).includes(role);

/** What the matrix allows the person (useAuth().can / canFull); without it, the role alone decides. */
export interface Allows { pageAccess?: IndividualPermissions; can: (code: string) => boolean; canFull: (code: string) => boolean }

/** May this person open this page? The owner: the role table; others: the matrix where the page names operations. */
export function pageAllowed(page: NavPage, role: string | null | undefined, allows?: Allows): boolean {
  if (!role) return false;
  if (role === "owner") return true;
  if (allows?.pageAccess?.mode === "individual") return allows.pageAccess.pages[canonicalPermissionPage(page.path)]?.view === true;
  if (page.cap && allows && role !== "owner") return page.cap.some((c) => (page.capFull ? allows.canFull(c) : allows.can(c)));
  return includes(page.roles, role);
}
/** Does this person see the page's link? (a page can be reachable but not advertised: `navRoles`) */
function pageListed(page: NavPage, role: string | null | undefined, allows?: Allows): boolean {
  if (allows?.pageAccess?.mode === "individual") return pageAllowed(page, role, allows);
  if (page.cap && allows && role !== "owner") return pageAllowed(page, role, allows);
  return includes(page.navRoles ?? page.roles, role);
}

/** May this role open the page at `pathname`? Unknown routes under a guarded layout are denied (fail closed). */
export function canOpen(role: string | null | undefined, pathname: string, allows?: Allows): boolean {
  const page = pageFor(pathname);
  return !!page && pageAllowed(page, role, allows);
}

/** Staff sidebar / top bar links for a role, in table order. */
export function staffNav(role: string | null | undefined, allows?: Allows): NavPage[] {
  return PAGES.filter((p) => p.area === "staff" && !p.hidden && pageListed(p, role, allows));
}

/** The order of a centre's tabs (the first it has is where its menu link leads). */
const HUB_ORDER: Record<HubId, string[]> = {
  guest: ["/staff/access-approvals", "/staff/arrivals", "/staff/identity-verification", "/staff/journey", "/staff/followups", "/staff/platforms", "/staff/inbox"],
  finance: ["/staff/payments", "/staff/orders", "/staff/expenses", "/staff/ledger", "/staff/accounts", "/staff/bank", "/staff/pos-settlement", "/staff/day-summary", "/staff/day-close", "/admin/review"],
  service: ["/staff/housekeeping", "/staff/codes", "/staff/tickets"],
  property: ["/admin/branches", "/admin/policies", "/admin/knowledge"],
};
/**
 * Where «السياسات» lives for a person: "section" of the knowledge page (they can open both), "page" (policies only: its own page),
 * "none". One rule for the route redirect, the section and the property tabs, so no gate is widened or lost.
 */
export function policiesPlacement(role: string | null | undefined, allows?: Allows): "section" | "page" | "none" {
  if (!canOpen(role, "/admin/policies", allows)) return "none";
  return canOpen(role, "/admin/knowledge", allows) ? "section" : "page";
}
/** The tabs of a centre for a role, in order (only pages the role sees). */
export function hubTabs(hub: HubId, role: string | null | undefined, allows?: Allows): NavPage[] {
  // the property centre holds admin pages, and the finance centre one (the owner-only review); every centre lists a page by the same pageListed rule as its menu link
  const pages = (hub === "property" || hub === "finance" ? PAGES.filter((p) => !p.hidden && pageListed(p, role, allows)) : staffNav(role, allows)).filter((p) => p.hub === hub);
  const tabs = HUB_ORDER[hub].map((path) => pages.find((p) => p.path === path)).filter((p): p is NavPage => !!p);
  // the policies live inside «قاعدة المعرفة» for whoever reaches it; a person who reaches only the policies page keeps its own tab
  return hub === "property" && tabs.some((t) => t.path === "/admin/knowledge") ? tabs.filter((t) => t.path !== "/admin/policies") : tabs;
}
/** The staff menu (6.2): pages outside the centres, in table order, and one entry per centre the role has any tab of. */
export function staffMenu(role: string | null | undefined, allows?: Allows): Array<NavPage & { members?: string[] }> {
  const out: Array<NavPage & { members?: string[] }> = [];
  const done = new Set<HubId>();
  for (const p of staffNav(role, allows)) {
    if (!p.hub) { out.push(p); continue; }
    if (done.has(p.hub)) continue;
    done.add(p.hub);
    const tabs = hubTabs(p.hub, role, allows);
    out.push({ ...p, path: tabs[0].path, label: HUBS[p.hub].label, icon: HUBS[p.hub].icon, members: tabs.map((t) => t.path) });
  }
  return out;
}

/** Admin sidebar groups for a role; empty groups are dropped. */
export function adminNav(role: string | null | undefined, allows?: Allows): Array<{ title: string; items: NavPage[] }> {
  const items = PAGES.filter((p) => p.area === "admin" && !p.hidden && pageListed(p, role, allows));
  return ADMIN_GROUP_ORDER.map((title) => ({ title, items: items.filter((p) => p.group === title) })).filter((g) => g.items.length > 0);
}

/** First admin page the role may open (used for the "لوحة الإدارة ↗" link), or null if none. */
export function firstAdminPath(role: string | null | undefined, allows?: Allows): string | null {
  return adminNav(role, allows)[0]?.items[0]?.path ?? null;
}

export const hasAdminAccess = (role: string | null | undefined, allows?: Allows) => firstAdminPath(role, allows) !== null;

/**
 * Where a role lands after signing in: the screen where its work starts (fewest clicks to the first task).
 * housekeeping → its task list; finance → the ledger; the supervisor (the front desk) → the units board (B11, the
 * owner's note 12); the owner and managers → the operations board.
 */
export function homeFor(role: string | null | undefined): string {
  if (role === "housekeeping") return "/staff/housekeeping";
  if (role === "finance") return "/admin/finance";
  if (role === "supervisor") return "/staff/rooms";
  return "/staff/dashboard";
}

/** One application menu. Existing route guards and capabilities remain authoritative. */
export function unifiedMenu(role: string | null | undefined, allows?: Allows): Array<NavPage & { members?: string[] }> {
 const primary = staffMenu(role, allows);
 const paths = new Set(primary.map(p => p.path));
 const admin = PAGES.filter(p => p.area === "admin" && !p.hidden && pageListed(p, role, allows) && !paths.has(p.path));
 return [...primary, ...admin];
}

/**
 * One app, grouped for presentation only: the staff entries (centres included) stay top-level, and every admin page the
 * person may see sits under ONE «الإدارة» entry, in its existing groups. Nothing is added or removed: the same
 * `pageListed` rule as `unifiedMenu` decides, so a page the person cannot open never appears.
 * Top-level count = staff entries + 1 (at most 10 for the owner; the limit is 12).
 */
/** Admin pages that render exactly the same component as a staff page (src/pages/admin/AdminReservations.tsx wraps StaffReservations). */
const SAME_SCREEN: Record<string, string> = { "/admin/reservations": "/staff/reservations" };
export interface MenuGroup { title: string; items: NavPage[] }
export function groupedMenu(role: string | null | undefined, allows?: Allows): { top: Array<NavPage & { members?: string[] }>; adminGroups: MenuGroup[] } {
  const full = staffMenu(role, allows);
  // The units board carries the role's operations board (StaffRooms embeds it), so a person who lists both sees ONE home entry; the operations page is a member of it
  // (the entry stays highlighted there). Presentation only: /staff/dashboard still opens (deep links, the in-page «مركز العمليات الكامل» link, the role's gates),
  // and a role with no units board keeps the operations entry as before.
  const hasHome = full.some((t) => t.path === "/staff/rooms") && full.some((t) => t.path === "/staff/dashboard");
  const top = hasHome ? full.filter((t) => t.path !== "/staff/dashboard").map((t) => (t.path === "/staff/rooms" ? { ...t, members: ["/staff/rooms", "/staff/dashboard"] } : t)) : full;
  // An admin link that opens the very same screen as a staff entry the person already sees is not listed twice.
  // Only presentation: the route stays open, and a person without the staff entry keeps the admin one.
  const shown = new Set(top.flatMap((t) => [t.path, ...(t.members ?? [])]));
  const propertyTabs = hubTabs("property", role, allows);
  const adminGroups = adminNav(role, allows)
    .map((g) => ({ ...g, items: g.items.filter((p) => p.hub !== "property" && !(SAME_SCREEN[p.path] && shown.has(SAME_SCREEN[p.path]))) }))
    .filter((g) => g.items.length > 0);
  // «بيانات المنشأة»: one entry (when the person lists any of its tabs) in place of three links in two admin groups
  if (propertyTabs.length) top.push({ ...propertyTabs[0], label: HUBS.property.label, icon: HUBS.property.icon, members: propertyTabs.map((t) => t.path) });
  return { top, adminGroups };
}
/** Top-level entries a person sees in the grouped menu. */
export const topLevelCount = (m: { top: unknown[]; adminGroups: unknown[] }) => m.top.length + (m.adminGroups.length ? 1 : 0);

/**
 * Role journeys (batch 3): which pages a role's phone bar prefers, in order. Presentation only: `pickTabs` keeps only pages
 * the role's own menu has, so nothing here opens a page or widens a permission.
 */
export function bottomTabPrefs(role: string | null | undefined): string[] {
  switch (role) {
    case "housekeeping": return ["/staff/housekeeping", "/staff/rooms", "/staff/dashboard"];
    case "finance": return ["/staff/payments", "/staff/reservations", "/staff/rooms"];
    default: return ["/staff/rooms", "/staff/access-approvals", "/staff/reservations", "/staff/payments"];
  }
}

/** Roles whose daily work is one centre: that centre leads the menu (the owner's order is pinned by tests and unchanged). */
const LEAD_CENTRE: Partial<Record<StaffRole, HubId>> = { housekeeping: "service", finance: "finance" };
export function orderTopForRole<T extends { path: string; label: string; members?: string[] }>(role: string | null | undefined, top: T[]): T[] {
  const hub = role ? LEAD_CENTRE[role as StaffRole] : undefined;
  if (!hub) return top;
  const lead = top.find((t) => t.label === HUBS[hub].label);
  return lead ? [lead, ...top.filter((t) => t !== lead)] : top;
}

/**
 * «الضيوف» chips on the existing «وصول اليوم» route (/staff/arrivals, open to all staff, so the host widens nothing): the chips are the existing guest pages, each under its own gate.
 * A chip shows for a person exactly when the old route opens for them (canOpen), so no gate is widened or lost; the old routes stay.
 */
export type GuestChipId = "identity" | "access" | "arrivals" | "payments" | "followups" | "platforms";
export const GUEST_CHIPS: ReadonlyArray<{ id: GuestChipId; label: string; path: string }> = [
  { id: "identity", label: "مطابقة الهويات", path: "/staff/identity-verification" },
  { id: "arrivals", label: "وصول اليوم", path: "/staff/arrivals" },
  { id: "access", label: "الوصول وتسليم الرمز", path: "/staff/access-approvals" },
  { id: "payments", label: "المدفوعات", path: "/staff/payments" },
  { id: "followups", label: "متابعة الإقامات", path: "/staff/followups" },
  { id: "platforms", label: "منصات", path: "/staff/platforms" },
];
export function guestChips(role: string | null | undefined, allows?: Allows) {
  return GUEST_CHIPS.filter((c) => canOpen(role, c.path, allows));
}

/**
 * «المالية» in workspaces (approved by the user at 01:18): the finance tabs grouped by the job, each member keeps its own route and
 * its own gate (a member shows for a person exactly when pageListed says so; a workspace with no member for them is dropped).
 * The owner-only review stays its own workspace. «مطابقة المنصات» moved to the guest centre (same page, same gate).
 */
export const FINANCE_WORKSPACES: ReadonlyArray<{ id: string; label: string; members: readonly string[] }> = [
  { id: "collect", label: "التحصيل", members: ["/staff/payments", "/staff/orders"] },
  { id: "eod", label: "نهاية اليوم", members: ["/staff/day-summary", "/staff/pos-settlement", "/staff/day-close"] },
  { id: "cash", label: "الصندوق والمصروفات", members: ["/staff/expenses", "/staff/ledger"] },
  { id: "books", label: "الحسابات والبنك", members: ["/staff/accounts", "/staff/bank"] },
  { id: "review", label: "المراجعة", members: ["/admin/review"] },
];
export function financeWorkspaces(role: string | null | undefined, allows?: Allows) {
  const tabs = hubTabs("finance", role, allows);
  return FINANCE_WORKSPACES.map((w) => ({ ...w, tabs: w.members.map((m) => tabs.find((t) => t.path === m)).filter((t): t is NavPage => !!t) })).filter((w) => w.tabs.length > 0);
}
