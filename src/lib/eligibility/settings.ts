import { z } from "zod";

/**
 * Configurable eligibility settings. Owner decisions (eligible categories,
 * caps, KYC verifier) are still open: these are safe placeholder defaults.
 * Mirrors CHECK constraints in 20261201090200_investor_profiles_eligibility.sql
 * (parity enforced by settings.test.ts).
 */
export const INVESTOR_CATEGORIES = ["staff", "faculty", "student", "alumni", "affiliate", "other"] as const;
export type InvestorCategory = (typeof INVESTOR_CATEGORIES)[number];

export const KYC_STATUSES = ["pending", "verified", "rejected", "expired"] as const;
export type KycStatus = (typeof KYC_STATUSES)[number];

/** Only 'verified' is accepted as a minimum for now. */
export const MIN_KYC_STATUSES = ["verified"] as const;

/** Placeholder pending owner decision: no code path behaves differently per value. */
export const KYC_VERIFIERS = ["manual_compliance", "hr", "provider"] as const;
export type KycVerifier = (typeof KYC_VERIFIERS)[number];
export const DEFAULT_KYC_VERIFIER: KycVerifier = "manual_compliance";

export const ELIGIBILITY_CODES = ["ELIGIBLE", "NOT_ELIGIBLE", "NOT_MEMBER"] as const;
export type EligibilityCode = (typeof ELIGIBILITY_CODES)[number];

/** CAP_EXCEEDED is reserved for Phase 8 subscriptions. A missing profile reports KYC_PENDING. */
export const ELIGIBILITY_REASONS = [
  "NOT_MEMBER",
  "KYC_PENDING",
  "KYC_REJECTED",
  "KYC_EXPIRED",
  "CATEGORY_NOT_ALLOWED",
  "CAP_EXCEEDED",
] as const;
export type EligibilityReason = (typeof ELIGIBILITY_REASONS)[number];

export const CONFLICT_DETAILS_MAX = 2000;
export const KYC_NOTE_MAX = 1000;

const positiveCap = z.number().finite().positive().nullable();

export const eligibilityRuleInputSchema = z.object({
  allowedCategories: z.array(z.enum(INVESTOR_CATEGORIES)).min(1).max(INVESTOR_CATEGORIES.length),
  minKycStatus: z.enum(MIN_KYC_STATUSES).default("verified"),
  kycVerifier: z.enum(KYC_VERIFIERS).default(DEFAULT_KYC_VERIFIER),
  perInvestorAnnualCap: positiveCap.default(null),
  perOfferingCap: positiveCap.default(null),
  perOfferingCapPct: z.number().finite().positive().max(100).nullable().default(null),
});
export type EligibilityRuleInput = z.infer<typeof eligibilityRuleInputSchema>;

export const eligibilityResultSchema = z.object({
  eligible: z.boolean(),
  code: z.enum(ELIGIBILITY_CODES),
  reasons: z.array(z.string()).default([]),
  rule_version: z.number().int().nullable().optional(),
  caps: z
    .object({
      per_investor_annual_cap: z.number().nullable().optional(),
      per_offering_cap: z.number().nullable().optional(),
      per_offering_cap_pct: z.number().nullable().optional(),
    })
    .nullable()
    .optional(),
});
export type EligibilityResult = z.infer<typeof eligibilityResultSchema>;

export const setKycInputSchema = z.object({
  institutionId: z.string().uuid(),
  userId: z.string().uuid(),
  status: z.enum(KYC_STATUSES),
  expiresAt: z.string().datetime({ offset: true }).nullable().default(null),
  note: z.string().trim().max(KYC_NOTE_MAX).nullable().default(null),
}).refine((v) => v.status !== "verified" || v.expiresAt !== null, {
  message: "KYC_EXPIRY_REQUIRED",
  path: ["expiresAt"],
});

export const setCategoryInputSchema = z.object({
  institutionId: z.string().uuid(),
  userId: z.string().uuid(),
  category: z.enum(INVESTOR_CATEGORIES).nullable(),
});

/** Lowest non-null cap wins when several apply. Returns null when no cap is set. */
export function effectiveCap(...caps: (number | null | undefined)[]): number | null {
  const set = caps.filter((c): c is number => typeof c === "number" && Number.isFinite(c) && c > 0);
  return set.length ? Math.min(...set) : null;
}

export function isKnownReason(reason: unknown): reason is EligibilityReason {
  return typeof reason === "string" && (ELIGIBILITY_REASONS as readonly string[]).includes(reason);
}
