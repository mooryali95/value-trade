import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import type { SupabaseClient } from "@supabase/supabase-js";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { isMissingDbObject, PENDING_DB_UPDATE } from "@/lib/db/missing-object";
import { toStableError } from "@/lib/ops/errors.server";
import { checkRateLimit } from "@/lib/security/rate-limit.server";
import {
  CONFLICT_DETAILS_MAX,
  eligibilityResultSchema,
  type EligibilityResult,
} from "@/lib/eligibility/settings";

/**
 * Investor self-view of eligibility and conflict declarations (Phase 3).
 * Read-only: eligibility is NOT enforced on trading yet (Phase 8).
 *
 * All calls use the caller's own Supabase client: get_my_eligibility,
 * declare_conflict and withdraw_conflict force auth.uid() in the database
 * (20261201090300). The RPCs are not in the generated types (types.ts is
 * frozen until Lovable regenerates it), hence the SupabaseClient casts.
 *
 * Live safety: any missing table/function maps to PENDING_DB_UPDATE.
 * Nothing here is ever sent to the investor assistant.
 */

/** Mirrors conflict_declarations_relationship_check (20261201090200). */
export const CONFLICT_RELATIONSHIPS = [
  "employee",
  "founder",
  "director",
  "advisor",
  "family",
  "shareholder",
  "supplier",
  "other",
] as const;
export type ConflictRelationship = (typeof CONFLICT_RELATIONSHIPS)[number];

/** Per-user declare_conflict limit: 10 per hour. */
export const DECLARE_CONFLICT_LIMIT = 10;
export const DECLARE_CONFLICT_WINDOW_SECONDS = 3600;

export type MyEligibilityEntry = { institutionId: string; result: EligibilityResult };
export type MyEligibilityView = { pendingDbUpdate: boolean; entries: MyEligibilityEntry[] };

export type MyConflict = {
  id: string;
  institutionId: string;
  companyId: string | null;
  counterparty: string | null;
  relationship: string;
  details: string | null;
  createdAt: string;
  withdrawnAt: string | null;
};
export type MyConflictsView = { pendingDbUpdate: boolean; conflicts: MyConflict[] };

/** Known error codes raised by the self RPCs; anything else becomes a stable error. */
export const SELF_RPC_CODES = new Set(["FORBIDDEN", "TARGET_NOT_FOUND", "INVALID_INPUT", "INVALID_RELATIONSHIP", "DETAILS_TOO_LONG"]);

/** Pure: map a PostgREST error to a thrown code. Missing objects -> PENDING_DB_UPDATE. */
export function rpcErrorCode(error: unknown): string | null {
  if (!error) return null;
  if (isMissingDbObject(error)) return PENDING_DB_UPDATE;
  const msg = String((error as { message?: unknown }).message ?? "").trim();
  if (SELF_RPC_CODES.has(msg)) return msg;
  if ((error as { code?: unknown }).code === "23514") return "INVALID_INPUT";
  return null;
}

/** Pure: parse the jsonb returned by get_my_eligibility; malformed -> NOT_ELIGIBLE fallback (fail closed). */
export function parseEligibility(raw: unknown): EligibilityResult {
  const p = eligibilityResultSchema.safeParse(raw);
  if (p.success) return p.data;
  return { eligible: false, code: "NOT_ELIGIBLE", reasons: [] };
}

type Ctx = { supabase: unknown; userId: string };

export const getMyEligibility = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }): Promise<MyEligibilityView> => {
    const db = (context as Ctx).supabase as SupabaseClient;
    const { data: rows, error } = await db
      .from("institution_members")
      .select("institution_id")
      .eq("user_id", (context as Ctx).userId);
    if (error) {
      if (isMissingDbObject(error)) return { pendingDbUpdate: true, entries: [] };
      throw toStableError("eligibility.memberships", error);
    }
    const entries: MyEligibilityEntry[] = [];
    for (const r of (rows ?? []) as { institution_id: string }[]) {
      const { data, error: e } = await db.rpc("get_my_eligibility", { _inst: r.institution_id });
      if (e) {
        if (isMissingDbObject(e)) return { pendingDbUpdate: true, entries: [] };
        throw toStableError("eligibility.get", e);
      }
      entries.push({ institutionId: r.institution_id, result: parseEligibility(data) });
    }
    return { pendingDbUpdate: false, entries };
  });

type ConflictRow = {
  id: string;
  institution_id: string;
  company_id: string | null;
  counterparty: string | null;
  relationship: string;
  details: string | null;
  created_at: string;
  withdrawn_at: string | null;
};

export const listMyConflicts = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }): Promise<MyConflictsView> => {
    const db = (context as Ctx).supabase as SupabaseClient;
    // RLS limits SELECT to the caller's own rows in institutions they belong to.
    const { data, error } = await db
      .from("conflict_declarations")
      .select("id, institution_id, company_id, counterparty, relationship, details, created_at, withdrawn_at")
      .eq("user_id", (context as Ctx).userId)
      .order("created_at", { ascending: false })
      .limit(200);
    if (error) {
      if (isMissingDbObject(error)) return { pendingDbUpdate: true, conflicts: [] };
      throw toStableError("conflict.list", error);
    }
    return {
      pendingDbUpdate: false,
      conflicts: ((data ?? []) as ConflictRow[]).map((c) => ({
        id: c.id,
        institutionId: c.institution_id,
        companyId: c.company_id,
        counterparty: c.counterparty,
        relationship: c.relationship,
        details: c.details,
        createdAt: c.created_at,
        withdrawnAt: c.withdrawn_at,
      })),
    };
  });

export const declareConflictInputSchema = z
  .object({
    institutionId: z.string().uuid(),
    companyId: z.string().uuid().nullable().default(null),
    counterparty: z.string().trim().max(200).nullable().default(null),
    relationship: z.enum(CONFLICT_RELATIONSHIPS),
    details: z.string().trim().max(CONFLICT_DETAILS_MAX).nullable().default(null),
  })
  .refine((v) => v.companyId !== null || (v.counterparty !== null && v.counterparty.length > 0), {
    message: "COMPANY_OR_COUNTERPARTY_REQUIRED",
  });

export const declareConflict = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((input: unknown) => {
    const p = declareConflictInputSchema.safeParse(input);
    if (!p.success) throw new Error("INVALID_INPUT");
    return p.data;
  })
  .handler(async ({ data, context }): Promise<{ id: string }> => {
    const ctx = context as Ctx;
    if (!(await checkRateLimit(`conflict-declare:${ctx.userId}`, DECLARE_CONFLICT_LIMIT, DECLARE_CONFLICT_WINDOW_SECONDS))) {
      throw new Error("RATE_LIMITED");
    }
    const { data: id, error } = await (ctx.supabase as SupabaseClient).rpc("declare_conflict", {
      _inst: data.institutionId,
      _company: data.companyId,
      _counterparty: data.counterparty || null,
      _relationship: data.relationship,
      _details: data.details || null,
    });
    if (error) {
      const code = rpcErrorCode(error);
      if (code) throw new Error(code);
      throw toStableError("conflict.declare", error);
    }
    return { id: String(id) };
  });

export const withdrawConflict = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((input: unknown) => {
    const p = z.object({ id: z.string().uuid() }).safeParse(input);
    if (!p.success) throw new Error("INVALID_INPUT");
    return p.data;
  })
  .handler(async ({ data, context }): Promise<{ withdrawn: boolean }> => {
    const { data: ok, error } = await ((context as Ctx).supabase as SupabaseClient).rpc("withdraw_conflict", {
      _id: data.id,
    });
    if (error) {
      const code = rpcErrorCode(error);
      if (code) throw new Error(code);
      throw toStableError("conflict.withdraw", error);
    }
    return { withdrawn: ok === true };
  });
