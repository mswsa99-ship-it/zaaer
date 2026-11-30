import { supabase } from "../lib/supabase";
import { useNavigate } from "react-router-dom";
import { useAuth } from "../lib/auth";
import { leaveOperatorHotel, operatorHotel, operatorHotelName } from "../lib/operatorEntry";

/** Shown only while a platform operator is inside a hotel (an explicit entry exists). «العودة للمنصة» drops the header and returns to the platform page. */
export function OperatorBanner() {
  const { refreshProfile } = useAuth();
  const navigate = useNavigate();
  if (!operatorHotel()) return null;
  async function back() { const org=operatorHotel(); if(org) await supabase.rpc("fn_operator_realtime_leave",{p_org:org}); leaveOperatorHotel(); await refreshProfile(); navigate("/platform"); }
  return (
    <div role="status" data-testid="operator-banner" className="flex items-center justify-between gap-3 border-b px-4 py-2 text-sm">
      <span data-testid="operator-hotel">أنت داخل الفندق{operatorHotelName() ? ` «${operatorHotelName()}»` : ""} كمشغّل منصة.</span>
      <button type="button" className="btn-outline min-h-11" data-testid="operator-leave" onClick={() => void back()}>العودة للمنصة</button>
    </div>
  );
}
