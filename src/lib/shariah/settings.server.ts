import type { SupabaseClient } from "@supabase/supabase-js";
import { supabaseAdmin } from "@/integrations/supabase/client.server";
import { isMissingDbObject } from "@/lib/db/missing-object";
import { MANDATORY_SHARIAH_SETTINGS, settingsFromRow, type ShariahSettings } from "./settings";

export const DEFAULT_INSTITUTION_ID = "00000000-0000-0000-0000-000000000001";

export type CompanyShariahSettings = ShariahSettings & { pendingDbUpdate: boolean };

/**
 * Server-only: the effective Shariah settings of a company's institution
 * (caller must already have verified company membership). Fails closed to
 * mandatory; pendingDbUpdate is true when the institution schema is missing.
 */
export async function loadCompanyShariahSettings(companyId: string): Promise<CompanyShariahSettings> {
  const db = supabaseAdmin as unknown as SupabaseClient;
  const { data: company, error: cErr } = await db
    .from("companies")
    .select("institution_id")
    .eq("id", companyId)
    .maybeSingle();
  if (cErr) return { ...MANDATORY_SHARIAH_SETTINGS, pendingDbUpdate: isMissingDbObject(cErr) };
  const institutionId = (company as { institution_id?: string } | null)?.institution_id ?? DEFAULT_INSTITUTION_ID;
  const { data: row, error } = await db
    .from("institution_shariah_settings")
    .select("mode, default_required, rescreen_interval_months, trading_effect")
    .eq("institution_id", institutionId)
    .maybeSingle();
  if (error) return { ...MANDATORY_SHARIAH_SETTINGS, pendingDbUpdate: isMissingDbObject(error) };
  return { ...settingsFromRow(row), pendingDbUpdate: false };
}
