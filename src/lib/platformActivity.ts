// Read-only view of the operator-dashboard 48h inactivity alert (DB: fn_platform_hotels, migration 0165).
// inactive_48h: true = alert, false = no alert, null = UNKNOWN (never shown as "no alert").
export interface ActivityFields {
  inactive_48h?: boolean | null;
  inactivity_reason?: string | null;
  last_activity_at?: string | null;
  activity_refresh_ok?: boolean | null;
}
export type ActivityTone = 'alert' | 'ok' | 'unknown';
export interface ActivityView { tone: ActivityTone; label: string; detail: string }

const FALSE_DETAIL: Record<string, string> = {
  staff_activity_within_48h: 'تفاعل الموظفون خلال آخر ٤٨ ساعة.',
  registered_within_48h: 'سُجّل الحساب قبل أقل من ٤٨ ساعة.',
  hotel_exited: 'الفندق منسحب من المنصة.',
};
const UNKNOWN_DETAIL: Record<string, string> = {
  snapshot_stale_refresh_unavailable: 'تعذّر تحديث الحالة، فلا تُعرض كحالة حديثة.',
  schema_drift_unverified_inventory: 'تعذّر التحقق من مصادر النشاط.',
  no_snapshot_yet: 'لم تُحسب حالة النشاط بعد.',
};

export function activityView(h: ActivityFields): ActivityView {
  const reason = h.inactivity_reason ?? '';
  if (h.inactive_48h === true) {
    return { tone: 'alert', label: 'بدون تفاعل ٤٨ ساعة', detail: 'لا دخول ولا إجراء ولا بيانات من الموظفين خلال ٤٨ ساعة.' };
  }
  if (h.inactive_48h === false) {
    return { tone: 'ok', label: 'لا تنبيه', detail: FALSE_DETAIL[reason] ?? '' };
  }
  const detail = reason.startsWith('unresolved_writer_activity')
    ? 'نشاط حديث في بيانات لا يمكن نسبتها للموظفين، فلا يوجد حكم نهائي.'
    : UNKNOWN_DETAIL[reason] ?? 'الحالة غير معروفة.';
  return { tone: 'unknown', label: 'غير معروف', detail };
}

export function activitySummary(hotels: ActivityFields[]): { alerts: number; unknown: number } {
  let alerts = 0, unknown = 0;
  for (const h of hotels) {
    if (h.inactive_48h === true) alerts++;
    else if (h.inactive_48h !== false) unknown++;
  }
  return { alerts, unknown };
}
