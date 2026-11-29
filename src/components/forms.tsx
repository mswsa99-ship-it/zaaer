import { useEffect, useId, useRef, useState, createContext, useContext, type ReactNode, type FormEvent, type InputHTMLAttributes } from "react";
import { X, Archive, Trash2, RotateCcw, AlertTriangle } from "lucide-react";
import { cn } from "../lib/utils";
import { ErrorBanner, Spinner } from "./ui";
import { opsApi, toArabicError, type DefinitionEntity } from "../lib/api";
import { formatMoneyInput, moneyTextToHalalas, sanitizeMoneyText } from "../lib/money";
import { numericText, hasNegativeSign } from "../lib/validation";

/**
 * Modal that never closes on its own after a failed save — the form keeps its values. GUEST-11 / A11Y: focus moves into
 * the dialog when it opens, Tab stays inside it, Escape closes it, and focus returns to the opener afterwards.
 */
export function Modal({ open, title, onClose, children, wide, closeLabel = "إغلاق" }: { open: boolean; title: string; onClose: () => void; children: ReactNode; wide?: boolean; closeLabel?: string }) {
  const box = useRef<HTMLDivElement>(null);
  const titleId = useId();
  const close = useRef(onClose); close.current = onClose;
  const dirty = useRef(false);   // IX-06: once something is typed, a stray tap on the backdrop no longer throws it away
  useEffect(() => {
    if (!open) return;
    dirty.current = false;
    const opener = document.activeElement as HTMLElement | null;
    const focusables = () => Array.from(box.current?.querySelectorAll<HTMLElement>('a[href], button:not([disabled]), input:not([disabled]):not([type="hidden"]), select:not([disabled]), textarea:not([disabled]), [tabindex]:not([tabindex="-1"])') ?? []).filter((el) => el.offsetParent !== null || el === document.activeElement);
    const first = focusables().find((el) => !el.hasAttribute("data-modal-close")) ?? focusables()[0];
    (first ?? box.current)?.focus();
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") { close.current(); return; }
      if (e.key !== "Tab") return;
      const list = focusables(); if (list.length === 0) return;
      const a = list[0], z = list[list.length - 1];
      if (e.shiftKey && (document.activeElement === a || !box.current?.contains(document.activeElement))) { e.preventDefault(); z.focus(); }
      else if (!e.shiftKey && (document.activeElement === z || !box.current?.contains(document.activeElement))) { e.preventDefault(); a.focus(); }
    };
    window.addEventListener("keydown", onKey);
    return () => { window.removeEventListener("keydown", onKey); if (opener && document.contains(opener)) opener.focus(); };
  }, [open]);
  if (!open) return null;
  return (
    <div className="fixed inset-0 z-50 flex items-end justify-center bg-ink-900/50 p-0 sm:items-center sm:p-4" onMouseDown={(e) => { if (e.target === e.currentTarget && !dirty.current) onClose(); }}>
      <div ref={box} tabIndex={-1} className={cn("card max-h-[92vh] supports-[height:100dvh]:max-h-[92dvh] w-full overflow-y-auto p-5 outline-none sm:p-6", wide ? "sm:max-w-3xl" : "sm:max-w-lg")} role="dialog" aria-modal="true" aria-labelledby={titleId} onInput={() => { dirty.current = true; }} onChange={() => { dirty.current = true; }}>
        <div className="mb-4 flex items-center justify-between">
          <h3 id={titleId} className="text-base font-semibold text-ink-800">{title}</h3>
          <button onClick={onClose} className="rounded-lg p-2 text-ink-400 hover:bg-ink-50 hover:text-ink-700" aria-label={closeLabel} data-modal-close=""><X className="h-4 w-4" /></button>
        </div>
        {children}
      </div>
    </div>
  );
}

export function Field({ label, children, hint, className, error }: { label: string; children: ReactNode; hint?: string; className?: string; error?: string | null }) {
  // U1 note 13 (WCAG 4.1.2): the field's control is named by its label for a screen reader, whatever control it holds
  const id = useId(); const box = useRef<HTMLDivElement>(null);
  useEffect(() => {
    const el = box.current?.querySelector<HTMLElement>("input:not([type=hidden]), select, textarea");
    if (el && !el.getAttribute("aria-label") && !el.getAttribute("aria-labelledby") && !(el as HTMLInputElement).labels?.length) el.setAttribute("aria-labelledby", id);
    // an error (or hint) is read with the control when it gets focus; the control's own describedby ids stay, ours is added or removed
    if (el) {
      const mine = id + "-d"; const rest = (el.getAttribute("aria-describedby") ?? "").split(/\s+/).filter((x) => x && x !== mine);
      const next = error || hint ? [...rest, mine] : rest;
      if (next.length) el.setAttribute("aria-describedby", next.join(" ")); else el.removeAttribute("aria-describedby");
    }
  });
  return (
    <div className={"min-w-0 " + (className ?? "")} ref={box}>
      <label className="label" id={id}>{label}</label>
      {children}
      {error ? <p className={FIELD_ERROR_CLASS} role="alert" id={id + "-d"}>{error}</p> : hint && <p className="mt-1 text-xs text-ink-400" id={id + "-d"}>{hint}</p>}
    </div>
  );
}

const FIELD_ERROR_CLASS = "mt-1 text-xs text-danger-600";
const NEGATIVE_NOTE_AR = "لا تُقبل القيم السالبة، ولن يُحفظ ما كتبته. اكتب رقمًا صحيحًا بدون إشارة سالب.";
/** 4.10: the one message for a minus typed into an amount or quantity field. */
export function NegativeNote({ show }: { show: boolean }) {
  return show ? <p className={FIELD_ERROR_CLASS} role="alert" data-testid="number-negative">{NEGATIVE_NOTE_AR}</p> : null;
}

/** 4.10: a save that is not an ActionForm asks this first. A refused (negative) number still visible in `scope` blocks it: the message goes to `report`, the field gets the focus, nothing is written. */
export function refusedFieldBlocks(report: (msg: string) => void, scope: ParentNode = document): boolean {
  const bad = scope.querySelector<HTMLInputElement>('input[data-refused="true"], input[data-money][aria-invalid="true"]');
  if (!bad) return false;
  report(BAD_AMOUNT_AR); bad.focus(); return true;
}

/**
 * A native number field (minutes, hours, counts). A negative is said out loud and is never passed up: the parent keeps its
 * last valid value, the typed text stays on screen with the message, and the message goes when the user types a valid number.
 */
export function PlainNumberInput(props: InputHTMLAttributes<HTMLInputElement>) {
  const [raw, setRaw] = useState<string | null>(null);   // the refused text while a negative is typed, else null
  const { onChange, onKeyDown, onPaste, value, ...rest } = props;
  const refused = raw !== null;
  return (
    <>
      <input {...rest} type="number" value={refused ? raw : value} aria-invalid={refused || rest["aria-invalid"] || undefined} data-refused={refused ? "true" : undefined}
        onKeyDown={(e) => { if (e.key === "-" || e.key === "\u2212") setRaw((r) => r ?? ""); onKeyDown?.(e); }}
        onPaste={(e) => { if (hasNegativeSign(e.clipboardData.getData("text"))) setRaw((r) => r ?? ""); onPaste?.(e); }}
        onChange={(e) => {
          const v = e.target.value;
          if (v.trim().startsWith("-") || Number(v) < 0) { setRaw(v); return; }
          if (refused && v === "" && !String((e.nativeEvent as InputEvent).inputType ?? "").startsWith("delete")) { setRaw(""); return; }   // a lone "-" reads as empty
          setRaw(null); onChange?.(e);
        }} />
      <NegativeNote show={refused} />
    </>
  );
}

/**
 * 0055 (SETUP-11): the number field of the system. A text field with a numeric keyboard, so Arabic digits are read
 * («٥» is 5) instead of being dropped by the browser and saved as 0. Empty is null; the value is checked on the server.
 */
export function NumberInput({ value, onChange, onCommit, decimals, disabled, placeholder, label, className, testId }: {
  value: number | null; onChange?: (v: number | null) => void; onCommit?: (v: number | null) => void; decimals?: boolean;
  disabled?: boolean; placeholder?: string; label?: string; className?: string; testId?: string;
}) {
  const [text, setText] = useState(value == null ? "" : String(value));
  const sent = useRef<number | null>(value);
  useEffect(() => { if (value !== sent.current) { sent.current = value; setText(value == null ? "" : String(value)); } }, [value]);
  const parse = (s: string) => (s === "" || s === "." ? null : Number(s));
  // 4.10: a typed minus is refused out loud. The text stays as typed, the parent keeps its last valid value (nothing is
  // converted and saved), the form blocks its save, and the message goes when the text is a valid number again.
  const [refused, setRefused] = useState(false);
  return (
    <>
    <input type="text" inputMode={decimals ? "decimal" : "numeric"} aria-invalid={refused || undefined} data-refused={refused ? "true" : undefined} autoComplete="off" value={text} disabled={disabled} placeholder={placeholder} aria-label={label}
      data-testid={testId} dir="ltr" className={cn("input tabular-nums", className)}
      onChange={(e) => {
        if (hasNegativeSign(e.target.value)) { setRefused(true); setText(e.target.value); return; }
        setRefused(false); const s = numericText(e.target.value, { decimals }); setText(s); const v = parse(s); sent.current = v; onChange?.(v);
      }}
      onBlur={() => { if (!refused) onCommit?.(parse(text)); }} />
    <NegativeNote show={refused} />
    </>
  );
}

/** SAR input that yields integer halalas. */
/** The one money field of the system (design system «AmountInput»): starts empty, never rewrites what the user is typing. */
/** The one character that was added to `before` to make `after` (after is exactly one longer). */
function insertedChar(before: string, after: string): string {
  let i = 0; while (i < before.length && before[i] === after[i]) i++;
  return after[i] ?? "";
}

export function MoneyInput({ valueHalalas, onChange, min = 0, disabled, placeholder, label, invalid }: { valueHalalas: number | null; onChange: (h: number | null) => void; min?: number; disabled?: boolean; placeholder?: string; label?: string; invalid?: boolean }) {
  const [text, setText] = useState(formatMoneyInput(valueHalalas));
  // the last value this field sent up: a different value arriving is set from outside (a suggestion, a reset) and shows
  // at once, even while the field has the focus; the field's own value never rewrites what the user is typing
  const sent = useRef<number | null>(valueHalalas);
  const [refused, setRefused] = useState(false);   // a keystroke the field did not accept is said out loud, never dropped silently
  useEffect(() => { if (valueHalalas !== sent.current) { sent.current = valueHalalas; setText(formatMoneyInput(valueHalalas)); } }, [valueHalalas]);
  return (
    <div className="relative">
      <input type="text" inputMode="decimal" autoComplete="off" data-money="" value={text} disabled={disabled} placeholder={placeholder ?? "0"} aria-label={label}
        onBlur={() => { if (refused) return; setText(formatMoneyInput(moneyTextToHalalas(text))); }}
        aria-invalid={refused || invalid || undefined}
        onChange={(e) => { const t = sanitizeMoneyText(e.target.value, min < 0); if (t == null && e.target.value.length === text.length + 1 && /^\d$/.test(insertedChar(text, e.target.value))) return;   // one extra DIGIT (a third decimal): not taken, the field keeps what it had; a letter, a minus or an exponent is refused out loud, never dropped silently (finance review: «-100» became «100», «1e3» became «13»)
          if (t == null) { setRefused(true); setText(e.target.value); sent.current = null; onChange(null); return; } setRefused(false); setText(t); const h = moneyTextToHalalas(t); sent.current = h; onChange(h); }}
        className="input pl-12 tabular-nums" dir="ltr" />
      <span className="pointer-events-none absolute inset-y-0 left-3 flex items-center text-xs text-ink-500">ر.س</span>
      {refused && <div data-testid="money-refused" className="mt-1"><ErrorBanner message={`القيمة المكتوبة غير صالحة ولن تُحفظ. صحّحها: اكتب أرقامًا فقط${min < 0 ? "" : " (بدون إشارة سالب)"}، وبحد أقصى خانتين بعد الفاصلة.`} /></div>}
    </div>
  );
}

export function SubmitRow({ busy, label, onCancel, danger, cancelLabel = "إلغاء" }: { busy: boolean; label: string; onCancel?: () => void; danger?: boolean; cancelLabel?: string }) {
  return (
    <div className="mt-5 flex gap-2">
      <button type="submit" disabled={busy} className={danger ? "btn-danger" : "btn-primary"}>{busy ? <Spinner className="h-4 w-4" /> : null} {label}</button>
      {onCancel && <button type="button" onClick={onCancel} className="btn-outline">{cancelLabel}</button>}
    </div>
  );
}

/** Generic form wrapper: shows the error inline and never clears the inputs on failure (U01). */
export const BAD_AMOUNT_AR = "أحد المبالغ المكتوبة غير صالح. صحّحه ثم احفظ.";
export function ActionForm({ onSubmit, children, error, staleWhen, clearOnEdit }: { onSubmit: () => Promise<void>; children: ReactNode; error?: string | null; staleWhen?: string; clearOnEdit?: boolean }) {
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  // a refusal belongs to the state it was refused in: when that state changes under the form (a deposit saved elsewhere on
  // the page), the message is out of date. The typed values stay.
  useEffect(() => { setErr(null); }, [staleWhen]);
  // 6.7 (U7): the lock is a ref, not only the busy state — two submits fired in the same tick (before the
  // disabled state renders) must still run onSubmit once, or a non-idempotent form writes twice.
  const inFlight = useRef(false);
  // the "correct it, then save" refusal goes as soon as no refused field is left in the form (4.10: it must not outlive the fix)
  const dropStaleRefusal = (f: HTMLFormElement) => { if (!f.querySelector('input[data-money][aria-invalid="true"], input[data-refused="true"]')) setErr((cur) => (cur === BAD_AMOUNT_AR ? null : cur)); };
  const submit = async (e: FormEvent) => {
    e.preventDefault();
    if (inFlight.current) return;
    // a money field that holds a refused value (pasted «-100», «1e3») blocks the save until the user corrects it
    const bad = (e.currentTarget as HTMLFormElement).querySelector<HTMLInputElement>('input[data-money][aria-invalid="true"], input[data-refused="true"]');
    if (bad) { setErr(BAD_AMOUNT_AR); bad.focus(); return; }
    inFlight.current = true; setBusy(true); setErr(null);
    try { await onSubmit(); } catch (ex) { setErr(toArabicError(ex)); } finally { inFlight.current = false; setBusy(false); }
  };
  return (
    <form onSubmit={submit} noValidate onInput={(e) => { if (clearOnEdit) setErr(null); else { const f = e.currentTarget; setTimeout(() => dropStaleRefusal(f), 0); } }} onChange={clearOnEdit ? () => setErr(null) : undefined}>{/* SETUP-15: our Arabic messages, not the browser's English ones */}
      {(err || error) && <div className="mb-3"><ErrorBanner message={err ?? error ?? ""} /></div>}
      <FormBusy.Provider value={busy}>{children}</FormBusy.Provider>
    </form>
  );
}
const FormBusy = createContext(false);
export const useFormBusy = () => useContext(FormBusy);

export function Submit({ label, onCancel, danger, cancelLabel }: { label: string; onCancel?: () => void; danger?: boolean; cancelLabel?: string }) {
  const busy = useFormBusy();
  return <SubmitRow busy={busy} label={label} onCancel={onCancel} danger={danger} cancelLabel={cancelLabel} />;
}

/**
 * 6.5 (U4): a long modal form keeps what was typed across a reload. While a NEW record's form is open the
 * draft is written to sessionStorage (debounced); the next time the form opens empty the stored draft is
 * offered — restored only on the user's click, never applied silently. A successful save calls `clearSaved`.
 * Editing an existing record is never persisted: the record itself is the source of truth.
 */
export function useFormDraft<T>({ storageKey, open, value, pristine, apply }: {
  storageKey: string | null;   // null disables persistence (no branch yet, or editing an existing record)
  open: boolean;               // the form is open
  value: T;                    // the current draft
  pristine: (v: T) => boolean; // true when nothing meaningful was typed
  apply: (v: T) => void;       // put a restored draft into the form
}): { saved: T | null; restoreSaved: () => void; clearSaved: () => void } {
  const [saved, setSaved] = useState<T | null>(null);
  const openedFor = useRef<string | null>(null);
  // load the stored draft once per form opening
  useEffect(() => {
    if (!open || !storageKey) { if (!open) openedFor.current = null; return; }
    if (openedFor.current === storageKey) return;
    openedFor.current = storageKey;
    try {
      const raw = sessionStorage.getItem(storageKey);
      const d = raw ? (JSON.parse(raw) as T) : null;
      setSaved(d && !pristine(d) ? d : null);
    } catch { setSaved(null); }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [open, storageKey]);
  // persist what is typed (debounced); a form emptied back to its start state removes its draft
  useEffect(() => {
    if (!open || !storageKey) return;
    // Keep an offered draft intact until it is restored or the user starts a replacement.
    if (saved && pristine(value)) return;
    const t = window.setTimeout(() => {
      try {
        if (pristine(value)) sessionStorage.removeItem(storageKey);
        else sessionStorage.setItem(storageKey, JSON.stringify(value));
      } catch { /* storage off */ }
    }, 300);
    return () => window.clearTimeout(t);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [open, storageKey, value, saved]);
  const restoreSaved = () => { if (saved) { apply(saved); setSaved(null); } };
  const clearSaved = () => { try { if (storageKey) sessionStorage.removeItem(storageKey); } catch { /* storage off */ } setSaved(null); };
  return { saved, restoreSaved, clearSaved };
}

/**
 * 6.5 for EDITING an existing record. The record stays the source of truth: what is kept is only the edited form values
 * (never fields listed in `omit`, e.g. a licence number), tied to the record's `version`. If the record changed since
 * (its version moved), the stored edit is dropped and never offered, so it cannot overwrite newer data. Offered back on a
 * click only; cleared on a successful save. sessionStorage, this tab, debounced like the new-record draft.
 */
export function useEditDraft<T extends object>({ storageKey, open, value, original, version, omit = [], apply }: {
  storageKey: string | null;      // null disables persistence (no user, no record)
  open: boolean;
  value: T;                       // the form values now
  original: T | null;             // the record as loaded (what "unchanged" means)
  version: number | string | null | undefined;
  omit?: string[];                // fields never written to storage
  apply: (v: T) => void;
}): { saved: Partial<T> | null; restoreSaved: () => void; clearSaved: () => void } {
  const [saved, setSaved] = useState<Partial<T> | null>(null);
  const openedFor = useRef<string | null>(null);
  const strip = (v: T) => { const o = { ...(v as Record<string, unknown>) }; for (const k of omit) delete o[k]; return o; };
  const same = (a: unknown, b: unknown) => JSON.stringify(a) === JSON.stringify(b);
  useEffect(() => {
    if (!open || !storageKey || !original) { if (!open) openedFor.current = null; return; }
    if (openedFor.current === storageKey) return;
    openedFor.current = storageKey;
    try {
      const raw = sessionStorage.getItem(storageKey);
      const env = raw ? (JSON.parse(raw) as { version?: unknown; value?: Partial<T> }) : null;
      if (!env || !env.value || String(env.version) !== String(version)) { if (raw) sessionStorage.removeItem(storageKey); setSaved(null); return; }
      setSaved(same({ ...strip(original), ...env.value }, strip(original)) ? null : env.value);
    } catch { setSaved(null); }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [open, storageKey, original]);
  useEffect(() => {
    if (!open || !storageKey || !original) return;
    if (saved && same(strip(value), strip(original))) return;   // an offered edit stays until restored or replaced
    const t = window.setTimeout(() => {
      try {
        if (same(strip(value), strip(original))) sessionStorage.removeItem(storageKey);
        else sessionStorage.setItem(storageKey, JSON.stringify({ version, value: strip(value) }));
      } catch { /* storage off */ }
    }, 300);
    return () => window.clearTimeout(t);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [open, storageKey, value, saved]);
  const restoreSaved = () => { if (saved && original) { apply({ ...original, ...saved } as T); setSaved(null); } };
  const clearSaved = () => { try { if (storageKey) sessionStorage.removeItem(storageKey); } catch { /* storage off */ } setSaved(null); };
  return { saved, restoreSaved, clearSaved };
}

/**
 * Sign-out: every unsaved draft of this tab is removed (new and edit drafts, and the expense and new-reservation forms'
 * drafts, which keep the typed guest name/phone), so the next person in the tab is never offered them. This only removes
 * data; it adds no retention.
 */
const DRAFT_KEY = /^zaaer:([a-z-]+-(draft|edit)|new-reservation):/;
export function clearAllDrafts() {
  try { for (const k of Object.keys(sessionStorage)) if (DRAFT_KEY.test(k)) sessionStorage.removeItem(k); } catch { /* storage off */ }
}
/**
 * Drafts written before keys carried the user: `zaaer:{branch|room-category|service}-draft:{one id}`. They are discarded,
 * never moved into a user's key (whose text it was is unknown).
 */
export function dropLegacyDrafts() {
  try { for (const k of Object.keys(sessionStorage)) if (/^zaaer:(branch|room-category|service)-draft:[^:]+$/.test(k)) sessionStorage.removeItem(k); } catch { /* storage off */ }
}

/** The banner offering an unsaved draft back (6.5): what it is, and the restore action. */
export function DraftRestoreBanner({ label, summary, onRestore }: { label: string; summary?: string | null; onRestore: () => void }) {
  return (
    <div className="mb-3 flex flex-wrap items-center gap-2 rounded-xl bg-brand-50 px-3 py-2 text-sm text-brand-700" data-testid="form-draft-restore">
      {label}{summary ? `: ${summary}` : ""}.
      <button type="button" className="btn-primary px-3 py-1 text-xs" onClick={onRestore}>استعادة المسودة</button>
    </div>
  );
}

export function ReasonInput({ value, onChange, label = "السبب (إلزامي)", placeholder }: { value: string; onChange: (v: string) => void; label?: string; placeholder?: string }) {
  return (
    <Field label={label}>
      <textarea value={value} onChange={(e) => onChange(e.target.value)} className="input" rows={2} placeholder={placeholder ?? "يُسجَّل السبب في سجل العمليات"} />
    </Field>
  );
}

/**
 * Archive / restore / delete controls for a definition. Delete is only offered after the server
 * confirms there are no dependencies; otherwise the dependency list is shown and archiving is suggested.
 */
export function DefinitionLifecycle({ entity, id, archived, onDone, compact }: { entity: DefinitionEntity; id: string; archived: boolean; onDone: () => void; compact?: boolean }) {
  const [mode, setMode] = useState<"idle" | "archive" | "delete" | "restore">("idle");
  const [reason, setReason] = useState("");
  const [deps, setDeps] = useState<Record<string, number> | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const DEP_LABELS: Record<string, string> = { room_categories: "أنواع وحدات", vouchers: "سندات", pos_settlements: "تسويات شبكة", platform_payouts: "إيداعات منصات", rate_calendar: "أسعار في التقويم", rooms: "وحدات", reservations: "حجوزات", staff: "موظفون", blocks: "بلوكات", floors: "طوابق", facilities: "مرافق", allocations: "تخصيصات", tasks: "مهام", keyboxes: "صناديق", services: "خدمات", charges: "بنود حجز" };

  const openDelete = async () => {
    setErr(null); setMode("delete"); setDeps(null);
    try { setDeps(await opsApi.dependencies(entity, id)); } catch (e) { setErr(toArabicError(e)); }
  };
  const run = async (fn: () => Promise<unknown>) => { setBusy(true); setErr(null); try { await fn(); setMode("idle"); setReason(""); onDone(); } catch (e) { setErr(toArabicError(e)); } finally { setBusy(false); } };
  const hasDeps = deps ? Object.values(deps).some((n) => n > 0) : true;

  return (
    <div className={compact ? "" : "mt-3 border-t border-ink-50 pt-3"}>
      <div className="flex flex-wrap gap-2">
        {!archived && <button type="button" onClick={() => { setMode("archive"); setErr(null); }} className="btn-outline text-xs"><Archive className="h-3.5 w-3.5" /> أرشفة</button>}
        {archived && <button type="button" onClick={() => run(() => opsApi.archiveDefinition(entity, id, "استعادة", false))} className="btn-outline text-xs"><RotateCcw className="h-3.5 w-3.5" /> استعادة</button>}
        <button type="button" onClick={openDelete} className="btn-ghost text-xs text-danger-600"><Trash2 className="h-3.5 w-3.5" /> حذف نهائي</button>
      </div>
      {err && <div className="mt-2"><ErrorBanner message={err} /></div>}
      {mode === "archive" && (
        <div className="mt-3 space-y-2 rounded-xl border border-ink-100 p-3">
          <ReasonInput value={reason} onChange={setReason} label="سبب الأرشفة (إلزامي)" />
          <p className="text-xs text-ink-400">الأرشفة تخفي العنصر من الاختيارات الجديدة وتبقي تاريخه كاملًا.</p>
          <div className="flex gap-2">
            <button type="button" disabled={busy || !reason.trim()} onClick={() => run(() => opsApi.archiveDefinition(entity, id, reason.trim(), true))} className="btn-primary text-xs">{busy ? <Spinner className="h-3.5 w-3.5" /> : <Archive className="h-3.5 w-3.5" />} تأكيد الأرشفة</button>
            <button type="button" onClick={() => setMode("idle")} className="btn-outline text-xs">إلغاء</button>
          </div>
        </div>
      )}
      {mode === "delete" && (
        <div className="mt-3 space-y-2 rounded-xl border border-danger-500/30 p-3">
          {deps === null && !err && <p className="text-xs text-ink-400">جارٍ فحص الارتباطات…</p>}
          {deps && hasDeps && (
            <div className="text-xs text-danger-600">
              <p className="flex items-center gap-1 font-medium"><AlertTriangle className="h-3.5 w-3.5" /> لا يمكن الحذف لارتباطه بـ:</p>
              <ul className="mt-1 space-y-0.5">{Object.entries(deps).filter(([, n]) => n > 0).map(([k, n]) => <li key={k}>• {n} {DEP_LABELS[k] ?? k}</li>)}</ul>
              <p className="mt-1 text-ink-500">يمكنك أرشفته بدلًا من الحذف.</p>
            </div>
          )}
          {deps && !hasDeps && <p className="text-xs text-ink-600">لا توجد ارتباطات. الحذف نهائي ويُسجَّل في سجل الإجراءات.</p>}
          <div className="flex gap-2">
            {deps && !hasDeps && <button type="button" disabled={busy} onClick={() => run(async () => { const r = await opsApi.deleteDefinition(entity, id); if (!r.ok) throw new Error(r.error ?? "HAS_DEPENDENCIES"); })} className="btn-danger text-xs">{busy ? <Spinner className="h-3.5 w-3.5" /> : <Trash2 className="h-3.5 w-3.5" />} تأكيد الحذف</button>}
            <button type="button" onClick={() => setMode("idle")} className="btn-outline text-xs">إغلاق</button>
          </div>
        </div>
      )}
    </div>
  );
}

export function ArchivedBadge({ archivedAt }: { archivedAt: string | null }) {
  if (!archivedAt) return null;
  return <span className="badge bg-ink-100 text-ink-500">مؤرشف</span>;
}

export function Toggle({ checked, onChange, label }: { checked: boolean; onChange: (v: boolean) => void; label: string }) {
  return (
    <label className="flex cursor-pointer items-center gap-2 text-sm text-ink-700 max-sm:min-h-11">
      <input type="checkbox" checked={checked} onChange={(e) => onChange(e.target.checked)} className="h-4 w-4 rounded border-ink-300 text-brand-600" />
      {label}
    </label>
  );
}
