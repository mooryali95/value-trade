/**
 * Dates in the app-wide style: Latin digits in both languages
 * ("ar-u-nu-latn"), Gregorian calendar, Riyadh time (the platform's
 * reference time zone). Every Intl date call lives in src/lib/format/.
 */
export type DateLang = "ar" | "en";

export const TIME_ZONE = "Asia/Riyadh";

export function dateLocale(lang: DateLang): string {
  return lang === "ar" ? "ar-u-nu-latn-ca-gregory" : "en-GB";
}

function toDate(iso: string | null | undefined): Date | null {
  if (!iso) return null;
  const d = new Date(iso);
  return Number.isNaN(d.getTime()) ? null : d;
}

/** "24 Sep 2026" / "24 سبتمبر 2026"; "" for a missing or invalid date. */
export function formatDay(iso: string | null | undefined, lang: DateLang, month: "short" | "long" = "short"): string {
  const d = toDate(iso);
  if (!d) return "";
  return new Intl.DateTimeFormat(dateLocale(lang), { timeZone: TIME_ZONE, day: "numeric", month, year: "numeric" }).format(d);
}

/** Day and time (hours:minutes). */
export function formatDayTime(iso: string | null | undefined, lang: DateLang): string {
  const d = toDate(iso);
  if (!d) return "";
  return new Intl.DateTimeFormat(dateLocale(lang), {
    timeZone: TIME_ZONE,
    day: "numeric",
    month: "short",
    year: "numeric",
    hour: "2-digit",
    minute: "2-digit",
  }).format(d);
}

/**
 * Optional Hijri (Umm al-Qura) day, Latin digits, Riyadh time. Use only as a
 * secondary label next to the Gregorian date, never in place of it.
 */
export function formatHijri(iso: string | null | undefined, lang: DateLang): string {
  const d = toDate(iso);
  if (!d) return "";
  const tag = lang === "ar" ? "ar-u-nu-latn-ca-islamic-umalqura" : "en-u-ca-islamic-umalqura";
  return new Intl.DateTimeFormat(tag, { timeZone: TIME_ZONE, day: "numeric", month: "long", year: "numeric" }).format(d);
}
