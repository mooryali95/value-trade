CREATE OR REPLACE FUNCTION public.is_company_member(_user_id uuid, _company_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT CASE
    WHEN COALESCE(current_setting('role', true), 'none') IN ('service_role', 'postgres', 'supabase_admin', 'none', '')
         AND COALESCE(auth.role(), '') IN ('', 'service_role')
         AND auth.uid() IS NULL
      THEN EXISTS (
        SELECT 1 FROM public.company_members
        WHERE user_id = _user_id
          AND company_id = _company_id
      )
    ELSE _user_id IS NOT NULL
         AND _user_id = auth.uid()
         AND EXISTS (
           SELECT 1 FROM public.company_members
           WHERE user_id = auth.uid()
             AND company_id = _company_id
         )
  END;
$$;

CREATE OR REPLACE FUNCTION public.is_company_owner(_user_id uuid, _company_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT CASE
    WHEN COALESCE(current_setting('role', true), 'none') IN ('service_role', 'postgres', 'supabase_admin', 'none', '')
         AND COALESCE(auth.role(), '') IN ('', 'service_role')
         AND auth.uid() IS NULL
      THEN EXISTS (
        SELECT 1 FROM public.company_members
        WHERE user_id = _user_id
          AND company_id = _company_id
          AND role = 'owner'
      )
    ELSE _user_id IS NOT NULL
         AND _user_id = auth.uid()
         AND EXISTS (
           SELECT 1 FROM public.company_members
           WHERE user_id = auth.uid()
             AND company_id = _company_id
             AND role = 'owner'
         )
  END;
$$;

CREATE OR REPLACE FUNCTION public.has_company_role(_user_id uuid, _company_id uuid, _role public.company_role)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT CASE
    WHEN COALESCE(current_setting('role', true), 'none') IN ('service_role', 'postgres', 'supabase_admin', 'none', '')
         AND COALESCE(auth.role(), '') IN ('', 'service_role')
         AND auth.uid() IS NULL
      THEN EXISTS (
        SELECT 1 FROM public.company_members
        WHERE user_id = _user_id
          AND company_id = _company_id
          AND role = _role
      )
    ELSE _user_id IS NOT NULL
         AND _user_id = auth.uid()
         AND EXISTS (
           SELECT 1 FROM public.company_members
           WHERE user_id = auth.uid()
             AND company_id = _company_id
             AND role = _role
         )
  END;
$$;

REVOKE ALL ON FUNCTION public.is_company_member(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_company_owner(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.has_company_role(uuid, uuid, public.company_role) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_company_member(uuid, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.is_company_owner(uuid, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.has_company_role(uuid, uuid, public.company_role) TO authenticated, service_role;

DROP POLICY IF EXISTS role_permissions_read ON public.role_permissions;
CREATE POLICY role_permissions_read ON public.role_permissions
  FOR SELECT TO authenticated
  USING (
    public.has_role(auth.uid(), 'platform_admin'::public.app_role)
    OR (
      role_scope = 'app'
      AND EXISTS (
        SELECT 1 FROM public.user_roles ur
        WHERE ur.user_id = auth.uid() AND ur.role::text = role_permissions.role
      )
    )
    OR (
      role_scope = 'institution'
      AND EXISTS (
        SELECT 1 FROM public.institution_members im
        WHERE im.user_id = auth.uid() AND im.role::text = role_permissions.role
      )
    )
    OR (
      role_scope = 'company'
      AND EXISTS (
        SELECT 1 FROM public.company_members cm
        WHERE cm.user_id = auth.uid() AND cm.role::text = role_permissions.role
      )
    )
  );