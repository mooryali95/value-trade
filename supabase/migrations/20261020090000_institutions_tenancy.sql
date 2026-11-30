-- =========================================================
-- Phase 2 / S2: Institution tenancy
-- institutions + default institution, companies.institution_id,
-- institution_members (backfilled + kept in sync), RLS helpers.
-- Idempotent; grants nothing to anon (see 20261015090000).
-- =========================================================

-- ---------- institution_role enum ----------
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_type t JOIN pg_namespace n ON n.oid = t.typnamespace
    WHERE n.nspname = 'public' AND t.typname = 'institution_role'
  ) THEN
    CREATE TYPE public.institution_role AS ENUM ('admin', 'member');
  END IF;
END $$;

-- ---------- institutions ----------
CREATE TABLE IF NOT EXISTS public.institutions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  slug text NOT NULL UNIQUE,
  name_ar text NOT NULL,
  name_en text NOT NULL,
  settings jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT institutions_slug_format CHECK (slug ~ '^[a-z0-9][a-z0-9-]{0,62}$'),
  CONSTRAINT institutions_settings_object CHECK (jsonb_typeof(settings) = 'object')
);

DROP TRIGGER IF EXISTS trg_institutions_updated ON public.institutions;
CREATE TRIGGER trg_institutions_updated BEFORE UPDATE ON public.institutions
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

INSERT INTO public.institutions (id, slug, name_ar, name_en)
VALUES ('00000000-0000-0000-0000-000000000001', 'default', 'المؤسسة الافتراضية', 'Default institution')
ON CONFLICT DO NOTHING;

-- ---------- default_institution_id() ----------
CREATE OR REPLACE FUNCTION public.default_institution_id()
RETURNS uuid
LANGUAGE sql
IMMUTABLE
SET search_path TO 'public'
AS $$ SELECT '00000000-0000-0000-0000-000000000001'::uuid $$;

-- ---------- companies.institution_id ----------
-- Literal constant default: metadata-only ALTER (no table rewrite).
ALTER TABLE public.companies
  ADD COLUMN IF NOT EXISTS institution_id uuid NOT NULL
  DEFAULT '00000000-0000-0000-0000-000000000001'::uuid;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'companies_institution_id_fkey'
      AND conrelid = 'public.companies'::regclass
  ) THEN
    ALTER TABLE public.companies
      ADD CONSTRAINT companies_institution_id_fkey
      FOREIGN KEY (institution_id) REFERENCES public.institutions(id) ON DELETE RESTRICT;
  END IF;
END $$;

CREATE INDEX IF NOT EXISTS companies_institution_id_idx ON public.companies (institution_id);

-- API callers (anon/authenticated) cannot choose their institution.
-- Caller detection copied from product_submissions_guard (20261008030000):
-- current_setting('role'), never current_user (owner inside SECURITY DEFINER).
CREATE OR REPLACE FUNCTION public.companies_institution_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  IF COALESCE(current_setting('role', true), 'none') IN ('anon', 'authenticated') THEN
    NEW.institution_id := public.default_institution_id();
  END IF;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_companies_institution_guard ON public.companies;
CREATE TRIGGER trg_companies_institution_guard BEFORE INSERT ON public.companies
  FOR EACH ROW EXECUTE FUNCTION public.companies_institution_guard();

-- ---------- institution_members ----------
CREATE TABLE IF NOT EXISTS public.institution_members (
  institution_id uuid NOT NULL REFERENCES public.institutions(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  role public.institution_role NOT NULL DEFAULT 'member',
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (institution_id, user_id)
);
CREATE INDEX IF NOT EXISTS institution_members_user_id_idx ON public.institution_members (user_id);

-- Backfill: company members -> member of the company's institution;
-- platform_admin -> admin of the default institution (upgrades on conflict).
INSERT INTO public.institution_members (institution_id, user_id, role)
SELECT DISTINCT c.institution_id, cm.user_id, 'member'::public.institution_role
FROM public.company_members cm
JOIN public.companies c ON c.id = cm.company_id
ON CONFLICT (institution_id, user_id) DO NOTHING;

INSERT INTO public.institution_members (institution_id, user_id, role)
SELECT DISTINCT public.default_institution_id(), ur.user_id, 'admin'::public.institution_role
FROM public.user_roles ur
WHERE ur.role = 'platform_admin'
ON CONFLICT (institution_id, user_id) DO UPDATE SET role = 'admin';

-- ---------- sync triggers (no drift after backfill) ----------
CREATE OR REPLACE FUNCTION public.company_members_sync_institution()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  INSERT INTO public.institution_members (institution_id, user_id, role)
  SELECT c.institution_id, NEW.user_id, 'member'::public.institution_role
  FROM public.companies c WHERE c.id = NEW.company_id
  ON CONFLICT (institution_id, user_id) DO NOTHING;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_company_members_sync_institution ON public.company_members;
CREATE TRIGGER trg_company_members_sync_institution AFTER INSERT ON public.company_members
  FOR EACH ROW EXECUTE FUNCTION public.company_members_sync_institution();

CREATE OR REPLACE FUNCTION public.user_roles_sync_institution()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  IF NEW.role = 'platform_admin' THEN
    INSERT INTO public.institution_members (institution_id, user_id, role)
    VALUES (public.default_institution_id(), NEW.user_id, 'admin')
    ON CONFLICT (institution_id, user_id) DO UPDATE SET role = 'admin';
  END IF;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_user_roles_sync_institution ON public.user_roles;
CREATE TRIGGER trg_user_roles_sync_institution AFTER INSERT ON public.user_roles
  FOR EACH ROW EXECUTE FUNCTION public.user_roles_sync_institution();

-- ---------- RLS helpers ----------
-- Deliberate departure from the spec's (uid, inst) signature: the caller is
-- always auth.uid(), so the helper cannot be used as a cross-tenant
-- membership oracle. Recorded in docs/internal-ipo/roadmap-v2.md.
CREATE OR REPLACE FUNCTION public.is_institution_member(_institution_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.institution_members
    WHERE institution_id = _institution_id AND user_id = auth.uid()
  )
$$;

CREATE OR REPLACE FUNCTION public.is_institution_admin(_institution_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.institution_members
    WHERE institution_id = _institution_id AND user_id = auth.uid() AND role = 'admin'
  )
$$;

REVOKE ALL ON FUNCTION public.is_institution_member(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.is_institution_admin(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_institution_member(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.is_institution_admin(uuid) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.default_institution_id() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.companies_institution_guard() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.company_members_sync_institution() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.user_roles_sync_institution() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.default_institution_id() TO service_role;

-- ---------- grants + RLS ----------
REVOKE ALL ON public.institutions FROM PUBLIC, anon, authenticated;
REVOKE ALL ON public.institution_members FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.institutions TO authenticated;
GRANT SELECT ON public.institution_members TO authenticated;
GRANT ALL ON public.institutions TO service_role;
GRANT ALL ON public.institution_members TO service_role;

ALTER TABLE public.institutions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.institution_members ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS institutions_select ON public.institutions;
CREATE POLICY institutions_select ON public.institutions
  FOR SELECT TO authenticated
  USING (public.is_institution_member(id) OR public.has_role(auth.uid(), 'platform_admin'));

DROP POLICY IF EXISTS institutions_service ON public.institutions;
CREATE POLICY institutions_service ON public.institutions
  FOR ALL TO service_role USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS institution_members_select ON public.institution_members;
CREATE POLICY institution_members_select ON public.institution_members
  FOR SELECT TO authenticated
  USING (
    user_id = auth.uid()
    OR public.is_institution_admin(institution_id)
    OR public.has_role(auth.uid(), 'platform_admin')
  );

DROP POLICY IF EXISTS institution_members_service ON public.institution_members;
CREATE POLICY institution_members_service ON public.institution_members
  FOR ALL TO service_role USING (true) WITH CHECK (true);

COMMENT ON TABLE public.institutions IS
  'Phase 2 tenancy root. Default institution 00000000-0000-0000-0000-000000000001 holds all pre-existing companies.';
COMMENT ON FUNCTION public.is_institution_member(uuid) IS
  'RLS helper: is auth.uid() a member of the institution. Takes no uid argument on purpose (no cross-tenant oracle).';
COMMENT ON FUNCTION public.is_institution_admin(uuid) IS
  'RLS helper: is auth.uid() an admin of the institution.';

-- ---------- self-check ----------
DO $$
DECLARE
  n int;
  fn text;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.institutions WHERE id = '00000000-0000-0000-0000-000000000001') THEN
    RAISE EXCEPTION 'TENANCY_CHECK_FAILED: default institution missing';
  END IF;

  SELECT count(*) INTO n FROM public.companies WHERE institution_id IS NULL;
  IF n > 0 THEN
    RAISE EXCEPTION 'TENANCY_CHECK_FAILED: % companies without institution', n;
  END IF;

  IF has_table_privilege('anon', 'public.institutions', 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
     OR has_table_privilege('anon', 'public.institution_members', 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') THEN
    RAISE EXCEPTION 'TENANCY_CHECK_FAILED: anon has privilege on tenancy tables';
  END IF;

  FOREACH fn IN ARRAY ARRAY[
    'public.default_institution_id()',
    'public.companies_institution_guard()',
    'public.company_members_sync_institution()',
    'public.user_roles_sync_institution()',
    'public.is_institution_member(uuid)',
    'public.is_institution_admin(uuid)'
  ] LOOP
    IF has_function_privilege('anon', fn, 'EXECUTE') THEN
      RAISE EXCEPTION 'TENANCY_CHECK_FAILED: anon can execute %', fn;
    END IF;
  END LOOP;

  FOREACH fn IN ARRAY ARRAY[
    'public.default_institution_id()',
    'public.companies_institution_guard()',
    'public.company_members_sync_institution()',
    'public.user_roles_sync_institution()'
  ] LOOP
    IF has_function_privilege('authenticated', fn, 'EXECUTE') THEN
      RAISE EXCEPTION 'TENANCY_CHECK_FAILED: authenticated can execute %', fn;
    END IF;
  END LOOP;

  SELECT count(*) INTO n FROM pg_policies
  WHERE schemaname = 'public'
    AND tablename IN ('institutions', 'institution_members')
    AND roles && ARRAY['public', 'anon']::name[];
  IF n > 0 THEN
    RAISE EXCEPTION 'TENANCY_CHECK_FAILED: % tenancy policies target anon/public', n;
  END IF;

  SELECT count(*) INTO n FROM pg_trigger
  WHERE NOT tgisinternal AND tgname IN (
    'trg_companies_institution_guard',
    'trg_company_members_sync_institution',
    'trg_user_roles_sync_institution'
  );
  IF n <> 3 THEN
    RAISE EXCEPTION 'TENANCY_CHECK_FAILED: expected 3 tenancy triggers, found %', n;
  END IF;
END $$;
