/**
 * Temporary server-side four-eyes guard for the Shariah review of a product
 * submission. The person who rules on a submission must not be the person
 * who submitted it, nor a member of the submitting company. This mirrors no
 * database rule yet (review_submission is unchanged); it runs in the server
 * function before the RPC until an equivalent check lands in SQL.
 */
export const FOUR_EYES_ERROR = "REVIEW_FOUR_EYES_VIOLATION" as const;

export type FourEyesInput = {
  reviewerId: string;
  submittedBy: string | null | undefined;
  /** User ids of the submitting company's members. */
  companyMemberIds: readonly (string | null | undefined)[];
};

export type FourEyesResult = { ok: true } | { ok: false; reason: "self_submitted" | "company_member" };

/** Pure check: no I/O, no throwing. */
export function checkFourEyes({ reviewerId, submittedBy, companyMemberIds }: FourEyesInput): FourEyesResult {
  const me = reviewerId.trim();
  if (!me) return { ok: false, reason: "self_submitted" };
  if (submittedBy && submittedBy.trim() === me) return { ok: false, reason: "self_submitted" };
  if (companyMemberIds.some((id) => typeof id === "string" && id.trim() === me)) {
    return { ok: false, reason: "company_member" };
  }
  return { ok: true };
}

/** Throws the stable error code when the guard refuses. */
export function assertFourEyes(input: FourEyesInput): void {
  if (!checkFourEyes(input).ok) throw new Error(FOUR_EYES_ERROR);
}
