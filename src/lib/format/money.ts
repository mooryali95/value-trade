/**
 * Money held in minor units (halalas: 1 SAR = 100 halalas), formatted with
 * exact integer arithmetic: the value is never converted to a float, so
 * amounts beyond Number.MAX_SAFE_INTEGER stay exact. Latin digits, grouping
 * with ",", two decimals. The currency code is opt-in (the trading currency
 * is otherwise not named in the app).
 */
export type MinorAmount = bigint | number | string;

function toBigInt(minor: MinorAmount): bigint | null {
  if (typeof minor === "bigint") return minor;
  if (typeof minor === "number") return Number.isSafeInteger(minor) ? BigInt(minor) : null;
  const s = minor.trim();
  return /^-?\d+$/.test(s) ? BigInt(s) : null;
}

function group(digits: string): string {
  return digits.replace(/\B(?=(\d{3})+(?!\d))/g, ",");
}

export interface FormatMoneyOptions {
  /** ISO 4217 code appended after the amount, e.g. "SAR". */
  currency?: string;
  /** Minor units per major unit as a power of ten (default 2: halalas). */
  scale?: number;
}

/**
 * "123456789" halalas -> "1,234,567.89". Invalid input (non-integer
 * number, non-numeric string) -> "—". Zero is never signed.
 */
export function formatMoneyMinor(minor: MinorAmount, options: FormatMoneyOptions = {}): string {
  const v = toBigInt(minor);
  if (v === null) return "—";
  const scale = options.scale ?? 2;
  const neg = v < 0n;
  const abs = (neg ? -v : v).toString().padStart(scale + 1, "0");
  const whole = abs.slice(0, abs.length - scale);
  const frac = abs.slice(abs.length - scale);
  const body = scale > 0 ? `${group(whole)}.${frac}` : group(whole);
  const out = `${neg ? "-" : ""}${body}`;
  return options.currency ? `${out} ${options.currency}` : out;
}
