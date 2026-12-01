/**
 * Single TS source for institution roles and permission actions.
 * Mirrors public.role_permissions (migration 20261201090100) and the
 * public.institution_role enum. Parity is enforced by permissions.test.ts.
 * The DB helper public.can(action, institution) remains authoritative server-side;
 * canRole() is only for UI hints.
 */

// compliance_officer is typed locally: src/integrations/supabase/types.ts is frozen.
export const INSTITUTION_ROLES = ["admin", "member", "compliance_officer"] as const;
export type InstitutionRole = (typeof INSTITUTION_ROLES)[number];

export const APP_ROLES = ["platform_admin"] as const;
export type AppRole = (typeof APP_ROLES)[number];

export const ACTIONS = [
  "compliance.view",
  "investor.list",
  "kyc.verify",
  "investor.set_category",
  "eligibility_rules.view",
  "eligibility_rules.publish",
  "conflict.view",
  "eligibility.view_self",
  "conflict.declare",
] as const;
export type Action = (typeof ACTIONS)[number];

export const ROLE_PERMISSIONS: {
  app: Record<AppRole, readonly Action[]>;
  institution: Record<InstitutionRole, readonly Action[]>;
} = {
  app: {
    platform_admin: [
      "compliance.view",
      "investor.list",
      "kyc.verify",
      "investor.set_category",
      "eligibility_rules.view",
      "eligibility_rules.publish",
      "conflict.view",
    ],
  },
  institution: {
    admin: [
      "compliance.view",
      "investor.list",
      "eligibility_rules.view",
      "eligibility_rules.publish",
      "eligibility.view_self",
      "conflict.declare",
    ],
    compliance_officer: [
      "compliance.view",
      "investor.list",
      "kyc.verify",
      "investor.set_category",
      "eligibility_rules.view",
      "conflict.view",
      "eligibility.view_self",
      "conflict.declare",
    ],
    member: ["eligibility.view_self", "conflict.declare"],
  },
};

export function isInstitutionRole(role: unknown): role is InstitutionRole {
  return typeof role === "string" && (INSTITUTION_ROLES as readonly string[]).includes(role);
}

export function isAction(action: unknown): action is Action {
  return typeof action === "string" && (ACTIONS as readonly string[]).includes(action);
}

/** UI hint only. Accepts any role strings (DB may return labels unknown to types.ts). */
export function canRole(roles: readonly (string | null | undefined)[] | null | undefined, action: string): boolean {
  if (!roles || !isAction(action)) return false;
  return roles.some((role) => {
    if (typeof role !== "string") return false;
    if ((APP_ROLES as readonly string[]).includes(role)) {
      return ROLE_PERMISSIONS.app[role as AppRole].includes(action);
    }
    return isInstitutionRole(role) && ROLE_PERMISSIONS.institution[role].includes(action);
  });
}
