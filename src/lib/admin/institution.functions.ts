import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import type { SupabaseClient } from "@supabase/supabase-js";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { isMissingDbObject, PENDING_DB_UPDATE } from "@/lib/db/missing-object";
import { toStableError } from "@/lib/ops/errors.server";
import {
  SHARIAH_MODES,
  SHARIAH_TRADING_EFFECTS,
  settingsFromRow,
  type ShariahSettings,
} from "@/lib/shariah/settings";

/**
 * Institution settings section (rendered on /workspace for platform admins
 * and institution admins; no dedicated route so src/routeTree.gen.ts is
 * untouched). Reads and writes go through supabaseAdmin after the
 * caller is checked here; the write RPC admin_update_institution_settings
 * (20261101090200, service_role only) checks the actor again and writes the
 * audit_log row in the same transaction.
 *
 * Live safety: until 20261020090000.. / 20261101090200 are applied through
 * Lovable, a missing table/function surfaces as PENDING_DB_UPDATE (the page
 * shows a "pending database update" notice) instead of an error.
 */

export type InstitutionAdminRow = {
  id: string;
  slug: string;
  nameAr: string;
  nameEn: string;
  settings: ShariahSettings;
};

/** canAdmin=false means the caller is not an admin: the section renders nothing. */
export type InstitutionAdminView = { canAdmin: boolean; pendingDbUpdate: boolean; institutions: InstitutionAdminRow[] };

type Ctx = { supabase: unknown; userId: string };

async function adminScope(context: Ctx): Promise<{ platformAdmin: boolean; adminOf: string[] | null }> {
  const { data: isAdmin } = await (context.supabase as SupabaseClient).rpc("has_role", {
    _user_id: context.userId,
    _role: "platform_admin",
  });
  if (isAdmin) return { platformAdmin: true, adminOf: [] };
  const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
  const { data, error } = await (supabaseAdmin as unknown as SupabaseClient)
    .from("institution_members")
    .select("institution_id")
    .eq("user_id", context.userId)
    .eq("role", "admin");
  if (error) {
    if (isMissingDbObject(error)) return { platformAdmin: false, adminOf: null };
    throw toStableError("institution.scope", error);
  }
  return { platformAdmin: false, adminOf: (data ?? []).map((r: { institution_id: string }) => r.institution_id) };
}

export const getInstitutionAdmin = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .handler(async ({ context }): Promise<InstitutionAdminView> => {
    const scope = await adminScope(context as Ctx);
    // adminOf === null: slice-1 tables are missing, so no institution admin can
    // exist yet; only platform_admin (resolved before that lookup) gets a view.
    if (scope.adminOf === null || (!scope.platformAdmin && scope.adminOf.length === 0)) {
      return { canAdmin: false, pendingDbUpdate: false, institutions: [] };
    }
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const db = supabaseAdmin as unknown as SupabaseClient;
    let q = db.from("institutions").select("id, slug, name_ar, name_en").order("created_at", { ascending: true });
    if (!scope.platformAdmin) q = q.in("id", scope.adminOf);
    const { data: insts, error } = await q;
    if (error) {
      if (isMissingDbObject(error)) return { canAdmin: true, pendingDbUpdate: true, institutions: [] };
      throw toStableError("institution.list", error);
    }
    const ids = (insts ?? []).map((i: { id: string }) => i.id);
    const { data: settings, error: sErr } = ids.length
      ? await db
          .from("institution_shariah_settings")
          .select("institution_id, mode, default_required, rescreen_interval_months, trading_effect")
          .in("institution_id", ids)
      : { data: [], error: null };
    if (sErr) {
      if (isMissingDbObject(sErr)) return { canAdmin: true, pendingDbUpdate: true, institutions: [] };
      throw toStableError("institution.settings", sErr);
    }
    const byId = new Map((settings ?? []).map((s: { institution_id: string }) => [s.institution_id, s]));
    // The write RPC is never called as a probe (it is a write path). If it is
    // not applied yet, a save fails with PENDING_DB_UPDATE and the section
    // switches to the "pending database update" notice.
    return {
      canAdmin: true,
      pendingDbUpdate: false,
      institutions: (insts ?? []).map((i: { id: string; slug: string; name_ar: string; name_en: string }) => ({
        id: i.id,
        slug: i.slug,
        nameAr: i.name_ar,
        nameEn: i.name_en,
        settings: settingsFromRow(byId.get(i.id)),
      })),
    };
  });

const UpdateInput = z.object({
  institutionId: z.string().uuid(),
  nameAr: z.string().trim().min(1).max(160),
  nameEn: z.string().trim().min(1).max(160),
  mode: z.enum(SHARIAH_MODES),
  defaultRequired: z.boolean(),
  rescreenIntervalMonths: z.number().int().min(1).max(60),
  tradingEffect: z.enum(SHARIAH_TRADING_EFFECTS),
});

const RPC_CODES = new Set([
  "FORBIDDEN",
  "INVALID_INPUT",
  "INVALID_NAME",
  "INVALID_MODE",
  "INVALID_INTERVAL",
  "INVALID_TRADING_EFFECT",
  "INSTITUTION_NOT_FOUND",
]);

export const updateInstitutionSettings = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((input: unknown) => {
    const p = UpdateInput.safeParse(input);
    if (!p.success) throw new Error("INVALID_INPUT");
    return p.data;
  })
  .handler(async ({ data, context }) => {
    const scope = await adminScope(context as Ctx);
    if (scope.adminOf === null) throw new Error(PENDING_DB_UPDATE);
    if (!scope.platformAdmin && !scope.adminOf.includes(data.institutionId)) throw new Error("FORBIDDEN");
    const { supabaseAdmin } = await import("@/integrations/supabase/client.server");
    const { data: row, error } = await (supabaseAdmin as unknown as SupabaseClient).rpc(
      "admin_update_institution_settings",
      {
        _institution_id: data.institutionId,
        _actor_id: context.userId,
        _name_ar: data.nameAr,
        _name_en: data.nameEn,
        _mode: data.mode,
        _default_required: data.defaultRequired,
        _rescreen_interval_months: data.rescreenIntervalMonths,
        _trading_effect: data.tradingEffect,
      },
    );
    if (error) {
      if (isMissingDbObject(error)) throw new Error(PENDING_DB_UPDATE);
      const code = (error.message ?? "").trim();
      if (RPC_CODES.has(code)) throw new Error(code);
      throw toStableError("institution.update", error);
    }
    return settingsFromRow(row);
  });
