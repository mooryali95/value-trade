/**
 * Required justification for admin money/unit movements (cash adjustments
 * and primary issuance). The note is written to the ledger row and the audit
 * trail, so an empty or token note ("x", "ok") is refused at the server-input
 * layer with a stable code. Pure module: shared by server validators and UI.
 */
export const ADMIN_NOTE_MIN_LENGTH = 5;
export const ADMIN_NOTE_MAX_LENGTH = 280;

/** Trims and validates; throws ADMIN_NOTE_REQUIRED (missing/too short) or INVALID_INPUT (wrong type/too long). */
export function parseRequiredAdminNote(note: unknown): string {
  if (note === undefined || note === null) throw new Error("ADMIN_NOTE_REQUIRED");
  if (typeof note !== "string") throw new Error("INVALID_INPUT");
  const trimmed = note.trim();
  if (trimmed.length > ADMIN_NOTE_MAX_LENGTH) throw new Error("INVALID_INPUT");
  if (trimmed.length < ADMIN_NOTE_MIN_LENGTH) throw new Error("ADMIN_NOTE_REQUIRED");
  return trimmed;
}

/** Client-side mirror for disabling/flagging the form before submit. */
export function isValidAdminNote(note: string): boolean {
  const n = note.trim().length;
  return n >= ADMIN_NOTE_MIN_LENGTH && n <= ADMIN_NOTE_MAX_LENGTH;
}
