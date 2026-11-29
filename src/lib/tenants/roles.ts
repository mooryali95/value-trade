import { z } from "zod";
import { Constants, type Database } from "@/integrations/supabase/types";

/**
 * Single source of role enums. Lists are derived from the generated
 * `Constants.public.Enums` (which mirror the Postgres enums app_role and
 * company_role); never redeclare these literals elsewhere.
 */

export type AppRole = Database["public"]["Enums"]["app_role"];
export type CompanyRole = Database["public"]["Enums"]["company_role"];
export type InvitableCompanyRole = Exclude<CompanyRole, "owner">;

export const APP_ROLES: readonly AppRole[] = Constants.public.Enums.app_role;
export const COMPANY_ROLES = Constants.public.Enums.company_role;

/** Roles an owner may invite or approve (only a platform admin appoints owners). */
export const INVITABLE_COMPANY_ROLES = COMPANY_ROLES.filter(
  (r): r is InvitableCompanyRole => r !== "owner",
) as readonly InvitableCompanyRole[];

export const AppRoleSchema = z.enum(Constants.public.Enums.app_role);
export const CompanyRoleSchema = z.enum(Constants.public.Enums.company_role);
export const InvitableCompanyRoleSchema = CompanyRoleSchema.exclude(["owner"]);
