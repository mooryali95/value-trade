import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import {
  INVESTOR_CATEGORIES,
  KYC_STATUSES,
  KYC_VERIFIERS,
  effectiveCap,
  eligibilityRuleInputSchema,
  setKycInputSchema,
} from "./settings";

const sql = readFileSync("supabase/migrations/20261201090200_investor_profiles_eligibility.sql", "utf8");
const quoted = (s: string) => [...s.matchAll(/'([^']+)'/g)].map((m) => m[1]);
function constraintBody(name: string): string {
  const i = sql.indexOf(`CONSTRAINT ${name} CHECK`);
  expect(i, name).toBeGreaterThan(-1);
  const end = sql.indexOf("CONSTRAINT", i + 10);
  return sql.slice(i, end === -1 ? undefined : end);
}

describe("settings parity with migration CHECKs", () => {
  it("investor_profiles category CHECK", () => {
    expect(quoted(constraintBody("investor_profiles_category_check"))).toEqual([...INVESTOR_CATEGORIES]);
  });
  it("eligibility_rules categories CHECK", () => {
    expect(quoted(constraintBody("eligibility_rules_categories_check"))).toEqual([...INVESTOR_CATEGORIES]);
  });
  it("kyc status and verifier CHECKs", () => {
    expect(quoted(constraintBody("investor_profiles_kyc_status_check"))).toEqual([...KYC_STATUSES]);
    expect(quoted(constraintBody("eligibility_rules_verifier_check"))).toEqual([...KYC_VERIFIERS]);
  });
  it("has six categories", () => {
    expect(INVESTOR_CATEGORIES).toHaveLength(6);
  });
});

describe("schemas", () => {
  it("defaults rule to no caps and manual compliance", () => {
    const r = eligibilityRuleInputSchema.parse({ allowedCategories: ["staff"] });
    expect(r.perInvestorAnnualCap).toBeNull();
    expect(r.kycVerifier).toBe("manual_compliance");
    expect(r.minKycStatus).toBe("verified");
  });
  it("rejects bad caps and categories", () => {
    expect(eligibilityRuleInputSchema.safeParse({ allowedCategories: [] }).success).toBe(false);
    expect(eligibilityRuleInputSchema.safeParse({ allowedCategories: ["vip"] }).success).toBe(false);
    expect(eligibilityRuleInputSchema.safeParse({ allowedCategories: ["staff"], perOfferingCap: 0 }).success).toBe(false);
    expect(eligibilityRuleInputSchema.safeParse({ allowedCategories: ["staff"], perOfferingCapPct: 101 }).success).toBe(false);
  });
  it("verified KYC requires expiry", () => {
    const base = {
      institutionId: "11111111-1111-4111-8111-111111111111",
      userId: "22222222-2222-4222-8222-222222222222",
      status: "verified",
    };
    expect(setKycInputSchema.safeParse(base).success).toBe(false);
    expect(setKycInputSchema.safeParse({ ...base, expiresAt: "2027-01-01T00:00:00Z" }).success).toBe(true);
  });
  it("lowest cap wins", () => {
    expect(effectiveCap(null, undefined)).toBeNull();
    expect(effectiveCap(500, null, 200)).toBe(200);
  });
});
