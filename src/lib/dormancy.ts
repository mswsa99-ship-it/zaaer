// Operator-dashboard view of the 30-day dormant-account ALERT (DB: fn_platform_dormancy_report, migration 0169). Alert only:
// the platform operator reviews and decides; nothing here deletes, suspends, messages or changes an account.
export interface DormancyRow {
  id: string; name_ar: string; verdict: string; completion_pct?: number | null; steps?: Record<string, boolean> | null;
  verdict_reasons?: string[] | null; owner_email?: string | null; last_login_at?: string | null; counter_start?: string | null;
  counter_basis?: string | null; invited_staff_count?: number | null; old_account_status?: string | null;
}
export type DormancyTone = 'review' | 'attention' | 'unknown';
export interface DormancyItem { id: string; name: string; tone: DormancyTone; label: string; pct: number | null; stepsDone: number | null; missing: string[]; reasons: string[]; contact: string | null; lastLogin: string | null; oldStatus: string }
const STEP_LABELS: Record<string, string> = {
  s01_hotel: 'الفندق', s02_active_branch: 'فرع بعد التسجيل', s03_unit_type: 'نوع وحدة', s04_unit: 'وحدة', s05_policy: 'سياسة', s06_facility: 'مرفق',
  s07_task_type: 'نوع مهمة', s08_service_or_product: 'خدمة أو منتج', s09_pricing_availability: 'تسعير أو إتاحة', s10_staff_invite: 'دعوة موظف',
};
export function stepLabel(k: string): string { return STEP_LABELS[k] ?? k; }
const OLD_SUFFIX = ' (old-account boundary not supplied: shown for review, not an exemption decision)';
/** Arabic text for the exact reason strings emitted by fn_platform_dormancy_report (0169). Anything not recognised is shown as unclassified with its original text, never dropped or guessed. */
function reasonAr(raw: string): string {
  const t = String(raw ?? '');
  let suffix = '';
  let b = t;
  if (b.endsWith(OLD_SUFFIX)) { b = b.slice(0, -OLD_SUFFIX.length); suffix = ' (لم يُحدَّد حدّ الحسابات القديمة: يُعرض للمراجعة وليس قرار استثناء)'; }
  const exact: Record<string, string> = {
    'hotel already exited (2.12 flow)': 'الفندق خرج من المنصة سابقًا',
    'account predates the operator-supplied old-account boundary (M2, operator-supplied display boundary)': 'الحساب أقدم من حدّ الحسابات القديمة الذي حدّده المشغّل',
    'estimated >200k rows without companion index': 'جدول كبير لم يُفحص (أكثر من ٢٠٠ ألف صف بلا فهرس مساند)، فالحالة غير معروفة',
    'staff data creation within 30 days': 'أنشأ الموظفون بيانات خلال ٣٠ يومًا',
    'registered less than 30 days ago': 'سُجّل الحساب قبل أقل من ٣٠ يومًا',
    'approved exclusion: any reservations': 'مستثنى: يوجد حجوزات',
    'approved exclusion: any financial data': 'مستثنى: توجد بيانات مالية',
    'approved exclusion: actual activity after registration (M3)': 'مستثنى: نشاط فعلي بعد التسجيل',
    'completion <=10%': 'التعبئة ١٠٪ أو أقل',
    'no login or data creation for 30 days': 'لا دخول ولا إنشاء بيانات منذ ٣٠ يومًا',
    'none of the protected-activity exclusions apply': 'لا ينطبق أي استثناء محمي (حجوزات أو بيانات مالية أو نشاط فعلي)',
    'ALERT ONLY: the operator decides; this function deletes nothing': 'تنبيه فقط: القرار للمشغّل والنظام لا يحذف شيئًا',
  };
  if (exact[b]) return exact[b] + suffix;
  if (/^over 10% of required content: never deleted, alert only/.test(b)) return 'التعبئة أعلى من ١٠٪: تنبيه فقط ولا حذف' + suffix;
  const m = /^counter reset by (.+)$/.exec(b);
  if (m) return 'أُعيد احتساب مدة الخمول بسبب: ' + m[1] + suffix;
  return 'سبب غير مصنّف: ' + t;
}
/** Rows that deserve operator attention. Exempt, active, exited rows are not listed; unknown verdicts are listed as unknown (never as "fine"). */
export function dormancyItems(rows: DormancyRow[]): DormancyItem[] {
  const out: DormancyItem[] = [];
  for (const r of rows) {
    const v = r.verdict ?? '';
    const tone: DormancyTone | null = v === 'dormant_review_alert' ? 'review' : v === 'alert_only_over_10pct' ? 'attention' : v.startsWith('unknown') ? 'unknown' : null;
    if (!tone) continue;
    const steps = r.steps ? Object.values(r.steps).filter(Boolean).length : null;
    out.push({
      id: r.id, name: r.name_ar, tone,
      label: tone === 'review' ? 'خامل ٣٠ يومًا، تعبئة ١٠٪ أو أقل' : tone === 'attention' ? 'خامل ٣٠ يومًا، تعبئة أعلى من ١٠٪' : 'غير معروف',
      pct: r.completion_pct ?? null, stepsDone: steps, missing: r.steps ? Object.entries(r.steps).filter(([, v]) => !v).map(([k]) => stepLabel(k)) : [], reasons: (r.verdict_reasons ?? []).map(reasonAr), contact: r.owner_email ?? null,
      lastLogin: r.last_login_at ?? null, oldStatus: r.old_account_status ?? 'unknown',
    });
  }
  return out;
}
