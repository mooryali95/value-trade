import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import type { CompanyShariahSettings } from "./settings.server";

export type { CompanyShariahSettings } from "./settings.server";

/**
 * The Shariah settings of a company's institution, for the issuer submit
 * wizard. Caller must be a member of the company. Live safety: if the
 * institution tables are not applied yet (or anything fails) this returns
 * mandatory, i.e. the pre-Phase-2 behavior.
 */
export const getCompanyShariahSettings = createServerFn({ method: "GET" })
  .middleware([requireSupabaseAuth])
  .inputValidator((input: unknown) => z.object({ companyId: z.string().uuid() }).parse(input))
  .handler(async ({ data, context }): Promise<CompanyShariahSettings> => {
    const { data: member } = await context.supabase.rpc("is_company_member", {
      _user_id: context.userId,
      _company_id: data.companyId,
    });
    if (!member) throw new Error("FORBIDDEN");
    const { loadCompanyShariahSettings } = await import("./settings.server");
    return loadCompanyShariahSettings(data.companyId);
  });
