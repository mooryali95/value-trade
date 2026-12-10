CREATE OR REPLACE FUNCTION public.has_role(_user_id uuid, _role public.app_role)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT CASE
    -- End users (a signed-in session) may only ask about themselves.
    WHEN COALESCE(current_setting('role', true), 'none') = 'anon' THEN false
    WHEN (COALESCE(current_setting('role', true), 'none') = 'authenticated' OR auth.uid() IS NOT NULL)
         AND (_user_id IS NULL OR _user_id IS DISTINCT FROM auth.uid()) THEN false
    ELSE EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = _user_id AND role = _role)
  END;
$function$;

REVOKE ALL ON FUNCTION public.has_role(uuid, public.app_role) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.has_role(uuid, public.app_role) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.brand_institution_id(_brand_id uuid)
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT x.institution_id
    FROM (
      SELECT COALESCE(c.institution_id, public.default_institution_id()) AS institution_id,
             b.published,
             b.company_id
        FROM public.brands b
        LEFT JOIN public.companies c ON c.id = b.company_id
       WHERE b.id = _brand_id
    ) x
   WHERE CASE
     WHEN COALESCE(current_setting('role', true), 'none') = 'anon' THEN false
     -- Trusted server callers keep the unrestricted lookup.
     WHEN COALESCE(current_setting('role', true), 'none') <> 'authenticated' AND auth.uid() IS NULL THEN true
     WHEN auth.uid() IS NULL THEN false
     WHEN public.has_role(auth.uid(), 'platform_admin') THEN true
     ELSE public.can_see_institution(x.institution_id)
          AND (x.published
               OR (x.company_id IS NOT NULL AND public.is_company_member(auth.uid(), x.company_id)))
   END
$function$;

REVOKE ALL ON FUNCTION public.brand_institution_id(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.brand_institution_id(uuid) TO authenticated, service_role;