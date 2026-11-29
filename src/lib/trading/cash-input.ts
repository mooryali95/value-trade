import { z } from "zod";
import { parseRequiredAdminNote } from "@/lib/admin/admin-note";

const AdjustInput = z.object({
  userId: z.string().uuid(),
  kind: z.enum(["deposit", "withdrawal", "adjustment"]),
  amount: z.number().positive().max(1_000_000_000),
});

export type AdjustCashInput = z.infer<typeof AdjustInput> & { note: string };

/**
 * The amount is a positive number of whole cents; the direction comes from
 * the kind (a withdrawal is posted negative). A justification note is
 * required (ADMIN_NOTE_REQUIRED). Malformed input is a stable code, never a
 * validation dump.
 */
export function parseAdjustInput(input: unknown): AdjustCashInput {
  const parsed = AdjustInput.safeParse(input);
  if (!parsed.success) {
    const field = parsed.error.issues[0]?.path[0];
    if (field === "amount") throw new Error("INVALID_AMOUNT");
    if (field === "userId") throw new Error("USER_NOT_FOUND");
    throw new Error("INVALID_INPUT");
  }
  const cents = Math.round(parsed.data.amount * 100);
  if (!Number.isSafeInteger(cents) || cents / 100 !== parsed.data.amount) throw new Error("INVALID_AMOUNT");
  const note = parseRequiredAdminNote((input as { note?: unknown }).note);
  return { ...parsed.data, note };
}
