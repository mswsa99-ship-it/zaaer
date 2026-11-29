/**
 * The data rules of migration 0047 (correction batch 1: the owner's notes 1, 4 and 14; decisions 2 and 6), in one place
 * for the forms (to warn as the user types) and the demo backend (to refuse as the server does). The server is the
 * authority; these functions mirror it rule for rule and throw the same «VALIDATION: …» codes.
 */

const ARABIC_DIGITS = "٠١٢٣٤٥٦٧٨٩";
const PERSIAN_DIGITS = "۰۱۲۳۴۵۶۷۸۹";

/** Arabic-Indic and Persian digits as 0–9. */
export function latinDigits(s: string): string {
  return s.replace(/[٠-٩۰-۹]/g, (c) => String(ARABIC_DIGITS.includes(c) ? ARABIC_DIGITS.indexOf(c) : PERSIAN_DIGITS.indexOf(c)));
}

const NAME_ALLOWED = /^[A-Za-zÀ-ÖØ-öø-ɏء-غـ-ْٰ-ۓ '’.-]+$/;
const NAME_LETTER = /[A-Za-zÀ-ÖØ-öø-ɏء-غف-يٱ-ۓ]/g;

/**
 * A person's name: letters (Arabic or Latin), spaces, hyphen, apostrophe, dot. User rule 25 Nov 13:17: every part (word) has
 * at least two letters («طه» is fine, «ا» alone is not) and a part made of one repeated letter («اااا», «xx») is refused.
 * The number of parts (word count) is a separate rule (checkNameParts) and is unchanged. Empty is left to «required».
 */
export function checkPersonName(name: string | null | undefined): void {
  const s = (name ?? "").trim();
  if (!s) return;
  if (!NAME_ALLOWED.test(s)) throw new Error("VALIDATION: name_letters_only");
  for (const part of s.split(/\s+/)) {
    const letters = part.match(NAME_LETTER) ?? [];
    if (letters.length < 2) throw new Error("VALIDATION: name_letters_only");
    if (new Set(letters.map((c) => c.toLowerCase())).size === 1) throw new Error("VALIDATION: name_letters_only");
  }
}

/**
 * A phone as it is kept: 05XXXXXXXX for a Saudi mobile (also written 5…, 9665…, +9665…, 009665…),
 * +<digits> for another country (+ or 00, then 8–15 digits). Null when empty and not required.
 */
export function checkPhone(phone: string | null | undefined, required: boolean): string | null {
  let d = latinDigits(phone ?? "").replace(/[\s()-]/g, "");
  if (!d) {
    if (required) throw new Error("VALIDATION: phone_required");
    return null;
  }
  if (d.startsWith("+")) d = "00" + d.slice(1);
  if (!/^\d+$/.test(d)) throw new Error("VALIDATION: phone_format");
  if (/^05\d{8}$/.test(d)) return d;
  if (/^5\d{8}$/.test(d)) return "0" + d;
  if (/^(00)?9665\d{8}$/.test(d)) return "0" + d.slice(-9);
  if (/^00[1-9]\d{7,14}$/.test(d) && !d.startsWith("00966")) return "+" + d.slice(2);
  throw new Error("VALIDATION: phone_format");
}

/** No one younger than 15 on the day the data is entered (dates as YYYY-MM-DD). */
export function checkMinAge(birth: string | null | undefined, today: string): void {
  if (!birth) return;
  const [y, m, dd] = today.split("-").map(Number);
  const limit = `${String(y - 15).padStart(4, "0")}-${String(m).padStart(2, "0")}-${String(dd).padStart(2, "0")}`;
  if (birth > limit) throw new Error("VALIDATION: minimum_age_15");
}

/** The latest birth date the form may offer today: exactly 15 years ago. */
export function maxBirthDate(today: string): string {
  const [y, m, d] = today.split("-").map(Number);
  return `${String(y - 15).padStart(4, "0")}-${String(m).padStart(2, "0")}-${String(d).padStart(2, "0")}`;
}

/** A national ID is 10 digits starting 1; an iqama 10 digits starting 2. */
export function checkIdentityNumber(type: string, number: string): void {
  if (type === "national_id" && !/^1\d{9}$/.test(number)) throw new Error("VALIDATION: identity_number_format");
  if (type === "iqama" && !/^2\d{9}$/.test(number)) throw new Error("VALIDATION: identity_number_format");
  // 0058 (GUEST-05): a passport or a GCC ID is told its own rule, not the Saudi one
  if (type === "gcc_id" && !/^[A-Za-z0-9]{6,15}$/.test(number)) throw new Error("VALIDATION: identity_number_format_gcc");
  if (type === "passport" && !/^[A-Za-z0-9]{5,12}$/.test(number)) throw new Error("VALIDATION: identity_number_format_passport");
}

/** 0058 (GUEST-05): the name as in the document — two parts for a passport or a GCC ID, three for a Saudi ID or iqama. */
export function checkNameParts(name: string, type: string): void {
  const short = type === "passport" || type === "gcc_id";
  if (String(name ?? "").trim().split(/\s+/).filter(Boolean).length < (short ? 2 : 3)) throw new Error(short ? "VALIDATION: full_name_two_parts" : "VALIDATION: full_name_three_parts");
}

/** 0058 (GUEST-07): the people registered with a document — everyone but the children under 15, never fewer than the adults. */
export function registrationTarget(r: { adults?: unknown; companions?: unknown; children_ages?: unknown }): number {
  const adults = Number(r.adults ?? 0), companions = Number(r.companions ?? 0), children = Array.isArray(r.children_ages) ? r.children_ages.length : 0;
  return Math.max(adults, adults + companions - children);
}

/** The form's live hint: the Arabic message for the rule a value breaks, or null when it passes. */
export function fieldError(check: () => unknown, messages: Record<string, string>): string | null {
  try {
    check();
    return null;
  } catch (e) {
    const code = String((e as Error).message).replace(/^VALIDATION:\s*/, "");
    return messages[code] ?? null;
  }
}

/** 0055: an email that can be a login (mirrors fn_valid_email). */
export function validEmail(s: string | null | undefined): boolean {
  const v = (s ?? "").trim();
  return v.length > 0 && v.length <= 254 && /^[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}$/.test(v);
}

/** A phone as the server keeps it (mirrors fn_normalize_phone): 9665XXXXXXXX for a Saudi mobile, the digits otherwise; null when it is not a phone. */
export function normalizePhone(p: string | null | undefined): string | null {
  let d = latinDigits(String(p ?? "")).replace(/\D/g, "");
  if (d.startsWith("00")) d = d.slice(2);
  if (/^05\d{8}$/.test(d)) return "966" + d.slice(1);
  if (/^5\d{8}$/.test(d)) return "966" + d;
  if (/^9665\d{8}$/.test(d)) return d;
  if (d.startsWith("966")) return null;
  return d.length >= 8 && d.length <= 15 ? d : null;
}

/** 0055 (SETUP-11): what a numeric field holds — Arabic digits read as Latin, every other character dropped. */
export function numericText(s: string, opts: { decimals?: boolean } = {}): string {
  const d = latinDigits(s).replace(/[٫,]/g, ".");
  return opts.decimals ? d.replace(/[^\d.]/g, "").replace(/(\..*)\./g, "$1") : d.replace(/\D/g, "");
}

/** 4.10: a minus sign in what was typed into a number field (hyphen, minus, en dash, fullwidth forms): the field drops it, and says so. */
export function hasNegativeSign(s: string): boolean { return /[-\u2212\u2013\uFE63\uFF0D]/.test(s); }

/** 0057 (FRONT-16): one repeated digit, or a straight run up or down («1234», «9876», «8901») */
export function weakKeyboxCode(c: string): boolean {
  if (c.length < 2) return false;
  if (/^(\d)\1+$/.test(c)) return true;
  let up = true, dn = true;
  for (let i = 1; i < c.length; i++) { const a = Number(c[i - 1]), b = Number(c[i]); if (b !== (a + 1) % 10) up = false; if (b !== (a + 9) % 10) dn = false; }
  return up || dn;
}

/**
 * 0075 (plan item 1.8): a unit's licence number as the server keeps it (mirrors fn_admin_set_room_license) — Latin
 * letters in capitals, digits, «-» and «/», 1 to 40 characters, starting with a letter or a digit; Arabic-Indic digits
 * read as Latin. Null when empty (the number is cleared); throws «VALIDATION: room_license» otherwise.
 */
export function normalizeUnitLicense(s: string | null | undefined): string | null {
  const v = latinDigits(s ?? "").trim();
  if (!v) return null;
  // the characters are checked as typed (ASCII letters only), then kept in capitals — as the server does
  if (v.length > 40 || !/^[A-Za-z0-9][A-Za-z0-9/-]*$/.test(v)) throw new Error("VALIDATION: room_license");
  return v.toUpperCase();
}
