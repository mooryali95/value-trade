import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import type { SupabaseClient } from "@supabase/supabase-js";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { isMissingDbObject, PENDING_DB_UPDATE } from "@/lib/db/missing-object";
import { toStableError } from "@/lib/ops/errors.server";
import {
  eligibilityRuleInputSchema,
  setCategoryInputSchema,
  setKycInputSchema,
} from "@/lib/eligibility/settings";

/**
 * Compliance section (Phase 3), mounted inside /admin/investors (no new
 * route). Permission checks call public.can(action, inst) server-side with
 * the caller's own client; a missing can() or any error counts as false.
 * Admin RPCs are service_role only and re-check the actor with _actor_can,
 * writing audit_log in the same transaction (20261201090300).
 *
 * Live safety: any missing table/function maps to PENDING_DB_UPDATE.
 * KYC notes and conflict details stay here: never sent to the assistant.
 */

export const COMPLIANCE_ACTIONS = [
  "compliance.view",
  "investor.list",
  "kyc.verify",
  "investor.set_category",
  "eligibility_rules.view",
  "eligibility_rules.publish",
  "conflict.view",
] as const;
export type ComplianceAction = (typeof COMPLIANCE_ACTIONS)[number];

export type InstitutionPermissions = {
  institutionId: string;
  nameAr: string;
  nameEn: string;
  actions: Record<ComplianceAction, boolean>;
};
export type CompliancePermissionsView = {
  /** True when at least one institution grants compliance.view. Drives tab visibility. */
  canView: boolean;
  pendingDbUpdate: boolean;
  institutions: InstitutionPermissions[];
};

const NONE: CompliancePermissionsView = { canView: false, pendingDbUpdate: false, institutions: [] };

/** Known codes raised by the admin RPCs. */
export const ADMIN_RPC_CODES = new Set([
  "FORBIDDEN",
  "SELF_ACTION_FORBIDDEN",
  "TARGET_NOT_FOUND",
  "INVALID_KYC_STATUS",
  "KYC_EXPIRY_REQUIRED",
  "NOTE_TOO_LONG",
  "INVALID_CATEGORY",
  "INVALID_INPUT",
]);

/** Pure: PostgREST error -> thrown code (missing objects -> PENDING_DB_UPDATE). */
export function adminRpcErrorCode(error: unknown): string | null {
  if (!error) return null;
  if (isMissingDbObject(error)) return PENDING_DB_UPDATE;
  const msg = String((error as { message?: unknown }).message ?? "").trim();
  if (ADMIN_RPC_CODES.has(msg)) return msg;
  if ((error as { code?: unknown }).code === "23514") return "INVALID_INPUT";
  return null;
}

/** Pure: a can() response is true only for a literal true with no error. */
export function canResult(res: { data: unknown; error: unknown } | null | undefined): boolean {
  return !!res && !res.error && res.data === true;
}

type Ctx = { supabase: unknown; userId: string };

async function callCan(db: SupabaseClient, action: string, inst: string): Promise<boolean> {
  try {
    return canResult(await db.rpc("can", { _action: action, _inst: inst }));
  } catch {
    return false;
  }
}

async function admin(): Promise<SupabaseClient> {
  const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
  return supabaseAdmin as unknown as SupabaseClient;
}

async function resolvePermissions(ctx: Ctx): Promise<CompliancePermissionsView> {
  const userDb = ctx.supabase as SupabaseClient;
  const db = await admin();
  const { data: isAdmin } = await userDb.rpc("has_role", { _user_id: ctx.userId, _role: "platform_admin" });
  let q = db.from("institutions").select("id, name_ar, name_en").order("created_at", { ascending: true });
  if (!isAdmin) {
    const { data: mem, error: mErr } = await db
      .from("institution_members")
      .select("institution_id")
      .eq("user_id", ctx.userId);
    if (mErr) {
      if (isMissingDbObject(mErr)) return NONE;
      throw toStableError("compliance.memberships", mErr);
    }
    const ids = (mem ?? []).map((r: { institution_id: string }) => r.institution_id);
    if (!ids.length) return NONE;
    q = q.in("id", ids);
  }
  const { data: insts, error } = await q;
  if (error) {
    if (isMissingDbObject(error)) return NONE;
    throw toStableError("compliance.institutions", error);
  }
  const institutions: InstitutionPermissions[] = [];
  for (const i of (insts ?? []) as { id: string; name_ar: string; name_en: string }[]) {
    const actions = {} as Record<ComplianceAction, boolean>;
    for (const a of COMPLIANCE_ACTIONS) actions[a] = await callCan(userDb, a, i.id);
    if (actions["compliance.view"]) institutions.push({ institutionId: i.id, nameAr: i.name_ar, nameEn: i.name_en, actions });
  }
  return { canView: institutions.length > 0, pendingDbUpdate: false, institutions };
}

/** Never throws: any failure (including a missing can()) means "no compliance access". */
export const getMyCompliancePermissions = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }): Promise<CompliancePermissionsView> => {
    try {
      return await resolvePermissions(context as Ctx);
    } catch {
      return NONE;
    }
  });

async function requireCan(ctx: Ctx, action: ComplianceAction, inst: string): Promise<void> {
  if (!(await callCan(ctx.supabase as SupabaseClient, action, inst))) throw new Error("FORBIDDEN");
}

async function adminRpc(scope: string, fn: string, args: Record<string, unknown>): Promise<unknown> {
  const { data, error } = await (await admin()).rpc(fn, args);
  if (error) {
    const code = adminRpcErrorCode(error);
    if (code) throw new Error(code);
    throw toStableError(scope, error);
  }
  return data;
}

const InstInput = z.object({ institutionId: z.string().uuid() });
function parseWith<T>(schema: z.ZodType<T>) {
  return (input: unknown): T => {
    const p = schema.safeParse(input);
    if (!p.success) throw new Error("INVALID_INPUT");
    return p.data;
  };
}

export type InvestorProfileRow = {
  userId: string;
  category: string | null;
  kycStatus: string;
  kycExpiresAt: string | null;
  verifiedBy: string | null;
  verifiedAt: string | null;
  kycNote: string | null;
  updatedAt: string | null;
};

export const listInvestorProfiles = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .inputValidator(parseWith(InstInput))
  .handler(async ({ data, context }): Promise<InvestorProfileRow[]> => {
    const ctx = context as Ctx;
    await requireCan(ctx, "investor.list", data.institutionId);
    const rows = (await adminRpc("compliance.profiles", "admin_list_investor_profiles", {
      _inst: data.institutionId,
      _actor: ctx.userId,
    })) as Record<string, string | null>[] | null;
    return (rows ?? []).map((r) => ({
      userId: String(r.user_id),
      category: r.category ?? null,
      kycStatus: String(r.kyc_status),
      kycExpiresAt: r.kyc_expires_at ?? null,
      verifiedBy: r.verified_by ?? null,
      verifiedAt: r.verified_at ?? null,
      kycNote: r.kyc_note ?? null,
      updatedAt: r.updated_at ?? null,
    }));
  });

export const setInvestorKyc = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator(parseWith(setKycInputSchema))
  .handler(async ({ data, context }) => {
    const ctx = context as Ctx;
    if (data.userId === ctx.userId) throw new Error("SELF_ACTION_FORBIDDEN");
    await requireCan(ctx, "kyc.verify", data.institutionId);
    await adminRpc("compliance.kyc", "admin_set_investor_kyc", {
      _inst: data.institutionId,
      _actor: ctx.userId,
      _user: data.userId,
      _status: data.status,
      _expires_at: data.expiresAt,
      _note: data.note || null,
    });
    return { ok: true as const };
  });

export const setInvestorCategory = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator(parseWith(setCategoryInputSchema))
  .handler(async ({ data, context }) => {
    const ctx = context as Ctx;
    if (data.userId === ctx.userId) throw new Error("SELF_ACTION_FORBIDDEN");
    await requireCan(ctx, "investor.set_category", data.institutionId);
    await adminRpc("compliance.category", "admin_set_investor_category", {
      _inst: data.institutionId,
      _actor: ctx.userId,
      _user: data.userId,
      _category: data.category,
    });
    return { ok: true as const };
  });

export type EligibilityRuleRow = {
  id: string;
  version: number;
  allowedCategories: string[];
  minKycStatus: string;
  kycVerifier: string;
  perInvestorAnnualCap: number | null;
  perOfferingCap: number | null;
  perOfferingCapPct: number | null;
  createdBy: string | null;
  createdAt: string;
};

const num = (v: unknown): number | null => (v === null || v === undefined ? null : Number(v));

export const getEligibilityRules = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .inputValidator(parseWith(InstInput))
  .handler(async ({ data, context }): Promise<EligibilityRuleRow[]> => {
    const ctx = context as Ctx;
    await requireCan(ctx, "eligibility_rules.view", data.institutionId);
    const rows = (await adminRpc("compliance.rules", "admin_get_eligibility_rules", {
      _inst: data.institutionId,
      _actor: ctx.userId,
    })) as Record<string, unknown>[] | null;
    return (rows ?? []).map((r) => ({
      id: String(r.id),
      version: Number(r.version),
      allowedCategories: Array.isArray(r.allowed_categories) ? r.allowed_categories.map(String) : [],
      minKycStatus: String(r.min_kyc_status),
      kycVerifier: String(r.kyc_verifier),
      perInvestorAnnualCap: num(r.per_investor_annual_cap),
      perOfferingCap: num(r.per_offering_cap),
      perOfferingCapPct: num(r.per_offering_cap_pct),
      createdBy: (r.created_by as string | null) ?? null,
      createdAt: String(r.created_at),
    }));
  });

const PublishInput = eligibilityRuleInputSchema.and(InstInput);

export const publishEligibilityRule = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator(parseWith(PublishInput))
  .handler(async ({ data, context }) => {
    const ctx = context as Ctx;
    await requireCan(ctx, "eligibility_rules.publish", data.institutionId);
    await adminRpc("compliance.publish", "admin_publish_eligibility_rule", {
      _inst: data.institutionId,
      _actor: ctx.userId,
      _allowed_categories: data.allowedCategories,
      _min_kyc_status: data.minKycStatus,
      _kyc_verifier: data.kycVerifier,
      _per_investor_annual_cap: data.perInvestorAnnualCap,
      _per_offering_cap: data.perOfferingCap,
      _per_offering_cap_pct: data.perOfferingCapPct,
    });
    return { ok: true as const };
  });

export type ConflictDeclarationRow = {
  id: string;
  userId: string;
  companyId: string | null;
  counterparty: string | null;
  relationship: string;
  details: string | null;
  createdAt: string;
  withdrawnAt: string | null;
};

export const listConflictDeclarations = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .inputValidator(parseWith(InstInput))
  .handler(async ({ data, context }): Promise<ConflictDeclarationRow[]> => {
    const ctx = context as Ctx;
    await requireCan(ctx, "conflict.view", data.institutionId);
    const rows = (await adminRpc("compliance.conflicts", "admin_list_conflict_declarations", {
      _inst: data.institutionId,
      _actor: ctx.userId,
    })) as Record<string, string | null>[] | null;
    return (rows ?? []).map((r) => ({
      id: String(r.id),
      userId: String(r.user_id),
      companyId: r.company_id ?? null,
      counterparty: r.counterparty ?? null,
      relationship: String(r.relationship),
      details: r.details ?? null,
      createdAt: String(r.created_at),
      withdrawnAt: r.withdrawn_at ?? null,
    }));
  });
