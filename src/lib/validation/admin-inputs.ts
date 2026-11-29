/** Client-side input checks for the admin investors page (moved verbatim, LFS-1). */
export const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
export const MAX_CASH_AMOUNT = 1_000_000_000;

/** Amount > 0, at most 1,000,000,000, with at most 2 decimals. */
export function validateAmount(v: string): boolean {
  const s = v.trim();
  if (!/^\d+(\.\d{1,2})?$/.test(s)) return false;
  const n = Number(s);
  return n > 0 && n <= MAX_CASH_AMOUNT;
}

export const SYMBOL_RE = /^[A-Za-z0-9._-]{1,32}$/;
