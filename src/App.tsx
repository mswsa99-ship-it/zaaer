import { operatorHotel, operatorNeedsPlatform } from "./lib/operatorEntry";
import { lazy, Suspense, useEffect } from "react";
import { Routes, Route, Navigate, useLocation } from "react-router-dom";
import { isDemo } from "./lib/supabase";
import { LoadingScreen } from "./components/ui";
import { useAuth } from "./lib/auth";
import { usePoliciesPlacement } from "./lib/useCanOpenPage";
import GuestLayout from "./layouts/GuestLayout";
import StaffLayout from "./layouts/StaffLayout";
import { RequireRole } from "./components/RequireRole";

import Landing from "./pages/guest/Landing";
import BookingLookup from "./pages/guest/BookingLookup";
import BookingNew from "./pages/guest/BookingNew";
import Registration from "./pages/guest/Registration";
import BookingStatus from "./pages/guest/BookingStatus";
import StaySummaryPage from "./pages/guest/StaySummary";
import CheckIn from "./pages/guest/CheckIn";
import Kiosk from "./pages/guest/Kiosk";
import Privacy from "./pages/guest/Privacy";
import Terms from "./pages/guest/Terms";

import OwnerRegister from "./pages/staff/OwnerRegister";
import OwnerSetup from "./pages/staff/OwnerSetup";
import StaffLogin from "./pages/staff/StaffLogin";
import ResetPassword from "./pages/staff/ResetPassword";
import GuestReview from "./pages/guest/GuestReview";

const StaffDashboard = lazy(() => import("./pages/staff/StaffDashboard"));
const StaffGuests = lazy(() => import("./pages/staff/StaffGuests"));
const StaffReservations = lazy(() => import("./pages/staff/StaffReservations"));
const StaffReservationDetail = lazy(() => import("./pages/staff/StaffReservationDetail"));
const IdentityVerification = lazy(() => import("./pages/staff/IdentityVerification"));
const StaffPayments = lazy(() => import("./pages/staff/StaffPayments"));
const AccessApprovals = lazy(() => import("./pages/staff/AccessApprovals"));
const StayFollowups = lazy(() => import("./pages/staff/StayFollowups"));
const PlatformCheck = lazy(() => import("./pages/staff/PlatformCheck"));
const DaySummary = lazy(() => import("./pages/staff/DaySummary"));
const StaffRooms = lazy(() => import("./pages/staff/StaffRooms"));
const Housekeeping = lazy(() => import("./pages/staff/Housekeeping"));
const Codes = lazy(() => import("./pages/staff/Codes"));
const Tickets = lazy(() => import("./pages/staff/Tickets"));
const Account = lazy(() => import("./pages/staff/Account"));
const Shortcuts = lazy(() => import("./pages/staff/Shortcuts"));
const Inbox = lazy(() => import("./pages/staff/Inbox"));
const StaffJourney = lazy(() => import("./pages/staff/StaffJourney"));
const StaffReservationNew = lazy(() => import("./pages/staff/StaffReservationNew"));
const PosSettlement = lazy(() => import("./pages/staff/PosSettlement"));
const DayClosing = lazy(() => import("./pages/staff/DayClosing"));
const Expenses = lazy(() => import("./pages/staff/Expenses"));
const Ledger = lazy(() => import("./pages/staff/Ledger"));
const Accounts = lazy(() => import("./pages/staff/Accounts"));
const BankMovements = lazy(() => import("./pages/staff/BankMovements"));
const ProductOrders = lazy(() => import("./pages/staff/ProductOrders"));
const PlatformHotels = lazy(() => import("./pages/admin/PlatformHotels"));
const AdminDashboard = lazy(() => import("./pages/admin/AdminDashboard"));
const AdminBranches = lazy(() => import("./pages/admin/AdminBranches"));
const AdminRoomCategories = lazy(() => import("./pages/admin/AdminRoomCategories"));
const AdminRooms = lazy(() => import("./pages/admin/AdminRooms"));
const AdminAvailability = lazy(() => import("./pages/admin/AdminAvailability"));
const AdminAvailabilityRules = lazy(() => import("./pages/admin/AdminAvailabilityRules"));
const AdminReservations = lazy(() => import("./pages/admin/AdminReservations"));
const AdminGuests = lazy(() => import("./pages/admin/AdminGuests"));
const AdminFinance = lazy(() => import("./pages/admin/AdminFinance"));
const AdminStaff = lazy(() => import("./pages/admin/AdminStaff"));
const AdminRoles = lazy(() => import("./pages/admin/AdminRoles"));
const AdminBookingSources = lazy(() => import("./pages/admin/AdminBookingSources"));
const AdminFinanceControls = lazy(() => import("./pages/admin/AdminFinanceControls"));
const AdminAiSettings = lazy(() => import("./pages/admin/AdminAiSettings"));
const AdminOrganization = lazy(() => import("./pages/admin/AdminOrganization"));
const AdminWhatsapp = lazy(() => import("./pages/admin/AdminWhatsapp"));
const AdminPaymentProviders = lazy(() => import("./pages/admin/AdminPaymentProviders"));
const AdminPolicies = lazy(() => import("./pages/admin/AdminPolicies"));
/** «السياسات» is a section of «قاعدة المعرفة»: whoever can open both goes there; whoever can open only the policies keeps the page. */
function PoliciesRoute() {
  const placement = usePoliciesPlacement();
  return placement === "section" ? <Navigate to="/admin/knowledge?section=policies" replace /> : <AdminPolicies />;
}
const AdminKnowledge = lazy(() => import("./pages/admin/AdminKnowledge"));
const AdminReports = lazy(() => import("./pages/admin/AdminReports"));
const AdminAuditLogs = lazy(() => import("./pages/admin/AdminAuditLogs"));
const AdminUsage = lazy(() => import("./pages/admin/AdminUsage"));
const AdminIntegrations = lazy(() => import("./pages/admin/AdminIntegrations"));
const AdminJourney = lazy(() => import("./pages/admin/AdminJourney"));
const AdminStructure = lazy(() => import("./pages/admin/AdminStructure"));
const AdminFacilities = lazy(() => import("./pages/admin/AdminFacilities"));
const AdminTaskTypes = lazy(() => import("./pages/admin/AdminTaskTypes"));
const AdminServices = lazy(() => import("./pages/admin/AdminServices"));
const AdminProducts = lazy(() => import("./pages/admin/AdminProducts"));
const AdminAssistant = lazy(() => import("./pages/admin/AdminAssistant"));
const AdminBackup = lazy(() => import("./pages/admin/AdminBackup"));
const AdminDataPurge = lazy(() => import("./pages/admin/AdminDataPurge"));
const AdminCashAccounts = lazy(() => import("./pages/admin/AdminCashAccounts"));
const AdminBankMail = lazy(() => import("./pages/admin/AdminBankMail"));
const AdminPlatformPayouts = lazy(() => import("./pages/admin/AdminPlatformPayouts"));
const AdminRates = lazy(() => import("./pages/admin/AdminRates"));
const AdminReview = lazy(() => import("./pages/admin/AdminReview"));
/** IX-08: the owner's screens load on first use, so the staff and guest pages start faster on a weak network */
/** demo only: the guest's WhatsApp as answered by the reception computer (runs the server's own code on demo data) */
const WhatsAppDemo = isDemo ? lazy(() => import("./pages/guest/WhatsAppDemo")) : null;
/** demo only (plan 3.3): the component gallery — every base component and its states on one page */
const DesignGallery = isDemo ? lazy(() => import("./pages/DesignGallery")) : null;

function LegacyLogin() {
  const location = useLocation();
  return <Navigate to={`/login${location.search}${location.hash}`} replace />;
}

function ProtectedStaff({ children, platform = false }: { children: React.ReactNode; platform?: boolean }) {
  const { session, loading, identityError, isPlatformOperator, profile } = useAuth();
  const location = useLocation();
  if (loading) return null;
  // A platform operator who is not hotel staff and has no entry (after leave, a failed switch, Back or a typed URL) has no hotel here: back to the platform page.
  if (operatorNeedsPlatform({ platform, signedIn: !!session, identityError: !!identityError, isPlatformOperator, hasProfile: !!profile, entry: operatorHotel() })) return <Navigate to="/platform" replace />;
  if (!session || identityError) return <Navigate to={`${platform ? "/platform/login" : "/login"}?returnTo=${encodeURIComponent(location.pathname)}`} replace />;
  return <>{children}</>;
}

/** A new page opens at its top: the previous page's scroll position never carries over (review 4). */
function ScrollToTop() {
  const { pathname } = useLocation();
  useEffect(() => { window.scrollTo(0, 0); document.querySelectorAll<HTMLElement>("main, [data-scroll-root]").forEach((el) => { el.scrollTop = 0; }); }, [pathname]);
  return null;
}

export default function App() {
  return (
    <Suspense fallback={<LoadingScreen />}>
    <ScrollToTop />
    <Routes>
      <Route path="/platform" element={<ProtectedStaff platform><PlatformHotels /></ProtectedStaff>} />
      {/* Guest */}
      <Route element={<GuestLayout />}>
        <Route path="/" element={<Landing />} />
        <Route path="/reception" element={<Landing />} />
        <Route path="/booking/lookup" element={<BookingLookup />} />
        <Route path="/booking/new" element={<BookingNew />} />
        <Route path="/booking/registration/:token" element={<Registration />} />
        <Route path="/booking/status/:token" element={<BookingStatus />} />
        <Route path="/booking/payment/:token" element={<BookingStatus />} />
        <Route path="/booking/summary/:token" element={<StaySummaryPage />} />
        <Route path="/booking/review/:token" element={<GuestReview />} />
        <Route path="/checkin/:token" element={<CheckIn />} />
        <Route path="/kiosk" element={<Kiosk />} />
        {WhatsAppDemo && <Route path="/whatsapp-demo" element={<Suspense fallback={<LoadingScreen />}><WhatsAppDemo /></Suspense>} />}
        <Route path="/privacy" element={<Privacy />} />
        <Route path="/terms" element={<Terms />} />
      </Route>

      {DesignGallery && <Route path="/design-gallery" element={<Suspense fallback={<LoadingScreen />}><DesignGallery /></Suspense>} />}

      {/* Staff login (public) */}
      <Route path="/owner/register" element={<OwnerRegister />} />
          <Route path="/owner/setup" element={<OwnerSetup />} />
      <Route path="/login" element={<StaffLogin />} />
      <Route path="/platform/login" element={<StaffLogin entry="platform" />} />
      <Route path="/staff/login" element={<LegacyLogin />} />
      {/* 0074: every e-mailed link (forgotten password, change, invitation) opens here; public — the link brings the session */}
      <Route path="/staff/reset-password" element={<ResetPassword />} />

      {/* Staff — session required (ProtectedStaff); role + authorised branch per page (RequireRole, table in lib/nav.ts) */}
      <Route element={<ProtectedStaff><StaffLayout /></ProtectedStaff>}>
        <Route element={<RequireRole />}>
          <Route path="/staff/dashboard" element={<StaffDashboard />} />
          <Route path="/staff/account" element={<Account />} />
          <Route path="/staff/shortcuts" element={<Shortcuts />} />
          <Route path="/staff/arrivals" element={<StaffGuests />} />
          <Route path="/staff/reservations" element={<StaffReservations />} />
          <Route path="/staff/reservations/new" element={<StaffReservationNew />} />
          <Route path="/staff/reservations/:id" element={<StaffReservationDetail />} />
          <Route path="/staff/identity-verification" element={<IdentityVerification />} />
          <Route path="/staff/payments" element={<StaffPayments />} />
          <Route path="/staff/orders" element={<ProductOrders />} />
          <Route path="/staff/pos-settlement" element={<PosSettlement />} />
          <Route path="/staff/day-close" element={<DayClosing />} />
          <Route path="/staff/expenses" element={<Expenses />} />
          <Route path="/staff/ledger" element={<Ledger />} />
          <Route path="/staff/accounts" element={<Accounts />} />
          <Route path="/staff/bank" element={<BankMovements />} />
          <Route path="/staff/access-approvals" element={<AccessApprovals />} />
          <Route path="/staff/followups" element={<StayFollowups />} />
          <Route path="/staff/platforms" element={<PlatformCheck />} />
          <Route path="/staff/day-summary" element={<DaySummary />} />
          <Route path="/staff/rooms" element={<StaffRooms />} />
          <Route path="/staff/housekeeping" element={<Housekeeping />} />
          <Route path="/staff/codes" element={<Codes />} />
          <Route path="/staff/tickets" element={<Tickets />} />
          <Route path="/staff/inbox" element={<Inbox />} />
          <Route path="/staff/journey" element={<StaffJourney />} />
        </Route>
      </Route>

      {/* Admin */}
      <Route element={<ProtectedStaff><StaffLayout /></ProtectedStaff>}>
        <Route element={<RequireRole />}>
          <Route path="/admin/dashboard" element={<AdminDashboard />} />
          <Route path="/admin/organization" element={<AdminOrganization />} />
          <Route path="/admin/branches" element={<AdminBranches />} />
          <Route path="/admin/room-categories" element={<AdminRoomCategories />} />
          <Route path="/admin/rooms" element={<AdminRooms />} />
          <Route path="/admin/structure" element={<AdminStructure />} />
          <Route path="/admin/facilities" element={<AdminFacilities />} />
          <Route path="/admin/task-types" element={<AdminTaskTypes />} />
          <Route path="/admin/services" element={<AdminServices />} />
          <Route path="/admin/products" element={<AdminProducts />} />
          <Route path="/admin/rates" element={<AdminRates />} />
          <Route path="/admin/availability" element={<AdminAvailability />} />
          <Route path="/admin/availability-rules" element={<AdminAvailabilityRules />} />
          <Route path="/admin/reservations" element={<AdminReservations />} />
          <Route path="/admin/guests" element={<AdminGuests />} />
          <Route path="/admin/guests/:id" element={<AdminGuests />} />
          <Route path="/admin/finance" element={<AdminFinance />} />
          <Route path="/admin/platform-payouts" element={<AdminPlatformPayouts />} />
          <Route path="/admin/cash-accounts" element={<AdminCashAccounts />} />
          <Route path="/admin/bank-mail" element={<AdminBankMail />} />
          {/* the key boxes moved to the one screen «الرموز» */}
          <Route path="/admin/keyboxes" element={<Navigate to="/staff/codes" replace />} />
          <Route path="/admin/staff" element={<AdminStaff />} />
          <Route path="/admin/roles" element={<AdminRoles />} />
          <Route path="/admin/booking-sources" element={<AdminBookingSources />} />
          <Route path="/admin/finance-controls" element={<AdminFinanceControls />} />
          <Route path="/admin/ai-settings" element={<AdminAiSettings />} />
          <Route path="/admin/whatsapp" element={<AdminWhatsapp />} />
          <Route path="/admin/assistant" element={<AdminAssistant />} />
          <Route path="/admin/backups" element={<AdminBackup />} />
          <Route path="/admin/data-purge" element={<AdminDataPurge />} />
          <Route path="/admin/payment-providers" element={<AdminPaymentProviders />} />
          <Route path="/admin/policies" element={<PoliciesRoute />} />
          <Route path="/admin/knowledge" element={<AdminKnowledge />} />
          <Route path="/admin/reports" element={<AdminReports />} />
          <Route path="/admin/audit-logs" element={<AdminAuditLogs />} />
          <Route path="/admin/usage" element={<AdminUsage />} />
          <Route path="/admin/review" element={<AdminReview />} />
          <Route path="/admin/integrations" element={<AdminIntegrations />} />
          <Route path="/admin/journey" element={<AdminJourney />} />
        </Route>
      </Route>

      <Route path="*" element={<Navigate to="/" replace />} />
    </Routes>
    </Suspense>
  );
}
