-- Phase 3: role -> action permission matrix + can() helper.
-- Mirrored by src/lib/tenants/permissions.ts (parity enforced by vitest).
-- No PII in this table. Apply after 20261201090000.

CREATE TABLE IF NOT EXISTS public.role_permissions (
  role_scope text NOT NULL CHECK (role_scope IN ('app', 'institution', 'company')),
  role text NOT NULL,
  action text NOT NULL,
  PRIMARY KEY (role_scope, role, action)
);

INSERT INTO public.role_permissions (role_scope, role, action) VALUES
  ('app', 'platform_admin', 'compliance.view'),
  ('app', 'platform_admin', 'investor.list'),
  ('app', 'platform_admin', 'kyc.verify'),
  ('app', 'platform_admin', 'investor.set_category'),
  ('app', 'platform_admin', 'eligibility_rules.view'),
  ('app', 'platform_admin', 'eligibility_rules.publish'),
  ('app', 'platform_admin', 'conflict.view'),
  ('institution', 'admin', 'compliance.view'),
  ('institution', 'admin', 'investor.list'),
  ('institution', 'admin', 'eligibility_rules.view'),
  ('institution', 'admin', 'eligibility_rules.publish'),
  ('institution', 'admin', 'eligibility.view_self'),
  ('institution', 'admin', 'conflict.declare'),
  ('institution', 'compliance_officer', 'compliance.view'),
  ('institution', 'compliance_officer', 'investor.list'),
  ('institution', 'compliance_officer', 'kyc.verify'),
  ('institution', 'compliance_officer', 'investor.set_category'),
  ('institution', 'compliance_officer', 'eligibility_rules.view'),
  ('institution', 'compliance_officer', 'conflict.view'),
  ('institution', 'compliance_officer', 'eligibility.view_self'),
  ('institution', 'compliance_officer', 'conflict.declare'),
  ('institution', 'member', 'eligibility.view_self'),
  ('institution', 'member', 'conflict.declare')
ON CONFLICT DO NOTHING;

ALTER TABLE public.role_permissions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.role_permissions FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.role_permissions TO authenticated;
GRANT ALL ON public.role_permissions TO service_role;

DROP POLICY IF EXISTS role_permissions_read ON public.role_permissions;
CREATE POLICY role_permissions_read ON public.role_permissions
  FOR SELECT TO authenticated USING (true);

-- Service-role helper: does _actor hold _action in _inst?
-- platform_admin (app scope) is the only cross-institution path.
CREATE OR REPLACE FUNCTION public._actor_can(_actor uuid, _inst uuid, _action text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT COALESCE(
    _actor IS NOT NULL AND _inst IS NOT NULL AND _action IS NOT NULL
    AND EXISTS (SELECT 1 FROM public.institutions i WHERE i.id = _inst)
    AND (
      EXISTS (
        SELECT 1 FROM public.institution_members m
        JOIN public.role_permissions rp
          ON rp.role_scope = 'institution' AND rp.role = m.role::text AND rp.action = _action
        WHERE m.institution_id = _inst AND m.user_id = _actor
      )
      OR EXISTS (
        SELECT 1 FROM public.user_roles ur
        JOIN public.role_permissions rp
          ON rp.role_scope = 'app' AND rp.role = ur.role::text AND rp.action = _action
        WHERE ur.user_id = _actor AND ur.role::text = 'platform_admin'
      )
    ), false)
$$;

CREATE OR REPLACE FUNCTION public.can(_action text, _inst uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT public._actor_can(auth.uid(), _inst, _action)
$$;

ALTER FUNCTION public._actor_can(uuid, uuid, text) OWNER TO postgres;
ALTER FUNCTION public.can(text, uuid) OWNER TO postgres;
REVOKE ALL ON FUNCTION public._actor_can(uuid, uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public._actor_can(uuid, uuid, text) TO service_role;
REVOKE ALL ON FUNCTION public.can(text, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.can(text, uuid) TO authenticated, service_role;

COMMENT ON FUNCTION public._actor_can(uuid, uuid, text) IS
  'SECURITY-APPROVED service_role: role_permissions lookup for an explicit actor; platform_admin is the only cross-institution path.';
COMMENT ON FUNCTION public.can(text, uuid) IS
  'SECURITY-APPROVED authenticated: boolean for auth.uid() only; false (never raises) for non-member, unknown institution or NULL input.';

DO $$
DECLARE n int;
BEGIN
  IF has_function_privilege('anon', 'public.can(text, uuid)', 'EXECUTE')
     OR has_function_privilege('anon', 'public._actor_can(uuid, uuid, text)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public._actor_can(uuid, uuid, text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'ROLE_PERMISSIONS_CHECK_FAILED: unexpected EXECUTE grant';
  END IF;
  IF has_table_privilege('anon', 'public.role_permissions', 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
     OR has_table_privilege('authenticated', 'public.role_permissions', 'INSERT,UPDATE,DELETE,TRUNCATE') THEN
    RAISE EXCEPTION 'ROLE_PERMISSIONS_CHECK_FAILED: unexpected table privilege';
  END IF;
  SELECT count(*) INTO n FROM public.role_permissions;
  IF n < 23 THEN
    RAISE EXCEPTION 'ROLE_PERMISSIONS_CHECK_FAILED: matrix not seeded (% rows)', n;
  END IF;
  SELECT count(*) INTO n FROM public.role_permissions rp
  WHERE rp.role_scope = 'institution'
    AND NOT EXISTS (
      SELECT 1 FROM pg_enum e JOIN pg_type t ON t.oid = e.enumtypid
      JOIN pg_namespace ns ON ns.oid = t.typnamespace
      WHERE ns.nspname = 'public' AND t.typname = 'institution_role' AND e.enumlabel = rp.role);
  IF n > 0 THEN
    RAISE EXCEPTION 'ROLE_PERMISSIONS_CHECK_FAILED: % institution roles not in institution_role enum', n;
  END IF;
END $$;
