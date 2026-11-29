import { describe, expect, it } from "vitest";
import { assertFourEyes, checkFourEyes, FOUR_EYES_ERROR } from "./four-eyes";
import { errorMessageKey } from "@/hooks/use-error-message";
import { en } from "@/lib/i18n/en";
import { ar } from "@/lib/i18n/ar";

const R = "reviewer-1";

describe("four-eyes review guard", () => {
  it("allows an independent reviewer", () => {
    expect(checkFourEyes({ reviewerId: R, submittedBy: "owner-1", companyMemberIds: ["owner-1", "m-2"] })).toEqual({ ok: true });
    expect(() => assertFourEyes({ reviewerId: R, submittedBy: "owner-1", companyMemberIds: [] })).not.toThrow();
  });

  it("refuses the submitter", () => {
    expect(checkFourEyes({ reviewerId: R, submittedBy: R, companyMemberIds: [] })).toEqual({ ok: false, reason: "self_submitted" });
    expect(() => assertFourEyes({ reviewerId: R, submittedBy: R, companyMemberIds: [] })).toThrow(new RegExp(`^${FOUR_EYES_ERROR}$`));
  });

  it("refuses a member of the submitting company", () => {
    expect(checkFourEyes({ reviewerId: R, submittedBy: "owner-1", companyMemberIds: [null, "m-2", R] })).toEqual({
      ok: false,
      reason: "company_member",
    });
  });

  it("tolerates missing data and refuses an empty reviewer id", () => {
    expect(checkFourEyes({ reviewerId: R, submittedBy: null, companyMemberIds: [undefined] })).toEqual({ ok: true });
    expect(checkFourEyes({ reviewerId: " ", submittedBy: null, companyMemberIds: [] }).ok).toBe(false);
  });

  it("has a translated message in both dictionaries", () => {
    const key = errorMessageKey(FOUR_EYES_ERROR);
    expect(key).toBeTruthy();
    expect(key! in en && key! in ar).toBe(true);
  });
});
