import { describe, it, expect } from "vitest";
import { Constants } from "@/integrations/supabase/types";
import {
  APP_ROLES,
  COMPANY_ROLES,
  INVITABLE_COMPANY_ROLES,
  AppRoleSchema,
  CompanyRoleSchema,
  InvitableCompanyRoleSchema,
} from "./roles";
import { INVITABLE_ROLES, COMPANY_ROLES as LABEL_COMPANY_ROLES, companyRoleKey, appRoleKey } from "./role-labels";

describe("role enums single source", () => {
  it("matches generated Constants exactly", () => {
    expect([...APP_ROLES]).toEqual([...Constants.public.Enums.app_role]);
    expect([...COMPANY_ROLES]).toEqual([...Constants.public.Enums.company_role]);
    expect(AppRoleSchema.options).toEqual([...Constants.public.Enums.app_role]);
    expect(CompanyRoleSchema.options).toEqual([...Constants.public.Enums.company_role]);
  });

  it("invitable roles are company roles minus owner, order preserved", () => {
    expect([...INVITABLE_COMPANY_ROLES]).toEqual(["finance", "shariah", "trader", "viewer"]);
    expect(InvitableCompanyRoleSchema.options).toEqual([...INVITABLE_COMPANY_ROLES]);
    expect(InvitableCompanyRoleSchema.safeParse("owner").success).toBe(false);
  });

  it("role-labels re-exports the same lists and labels every role", () => {
    expect(LABEL_COMPANY_ROLES).toBe(COMPANY_ROLES);
    expect(INVITABLE_ROLES).toBe(INVITABLE_COMPANY_ROLES);
    for (const r of COMPANY_ROLES) expect(companyRoleKey(r)).not.toBeNull();
    for (const r of APP_ROLES) expect(appRoleKey(r)).not.toBeNull();
  });
});
