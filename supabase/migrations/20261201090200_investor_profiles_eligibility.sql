-- Phase 3 (partial): investor profiles, versioned eligibility rules, conflict
-- declarations. Owner decisions (categories, caps, KYC verifier, SSO) are
-- still OPEN: everything here is a per-institution SETTING with safe
-- placeholder defaults (see docs/internal-ipo/phase-3-eligibility-settings.md).
--
-- Category list (single source, mirrored in src/lib/eligibility/settings.ts):
--   staff | faculty | student | alumni | affiliate | other
--
-- No KYC document columns and no storage bucket here (deferred). Authenticated
-- users get SELECT through RLS on their own rows only; every write goes through
-- SECURITY DEFINER RPCs (migration 20261201090300) or the triggers below.
-- Eligibility is NOT enforced on trading in this phase.

-- ---------- investor_profiles ----------
CREATE TABLE IF NOT EXISTS public.investor_profiles (
  institution_id uuid NOT NULL,
  user_id uuid NOT NULL,
  category text NULL,
  kyc_status text NOT NULL DEFAULT 'pending',
  kyc_expires_at timestamptz NULL,
  verified_by uuid NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  verified_at timestamptz NULL,
  kyc_note text NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (institution_id, user_id),
  CONSTRAINT investor_profiles_member_fkey FOREIGN KEY (institution_id, user_id)
    REFERENCES public.institution_members (institution_id, user_id) ON DELETE CASCADE,
  CONSTRAINT investor_profiles_category_check CHECK (
    category IS NULL OR category IN ('staff', 'faculty', 'student', 'alumni', 'affiliate', 'other')),
  CONSTRAINT investor_profiles_kyc_status_check CHECK (
    kyc_status IN ('pending', 'verified', 'rejected', 'expired')),
  CONSTRAINT investor_profiles_verified_needs_expiry CHECK (
    kyc_status <> 'verified' OR kyc_expires_at IS NOT NULL),
  CONSTRAINT investor_profiles_note_length CHECK (kyc_note IS NULL OR char_length(kyc_note) <= 1000)
);
CREATE INDEX IF NOT EXISTS investor_profiles_user_id_idx ON public.investor_profiles (user_id);

-- ---------- eligibility_rules (versioned, insert-only) ----------
CREATE TABLE IF NOT EXISTS public.eligibility_rules (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  institution_id uuid NOT NULL REFERENCES public.institutions(id) ON DELETE CASCADE,
  version integer NOT NULL,
  allowed_categories text[] NOT NULL
    DEFAULT ARRAY['staff', 'faculty', 'student', 'alumni', 'affiliate', 'other']::text[],
  -- Only 'verified' is accepted for now (documented placeholder).
  min_kyc_status text NOT NULL DEFAULT 'verified',
  -- Placeholder pending owner decision: no code path behaves differently per value.
  kyc_verifier text NOT NULL DEFAULT 'manual_compliance',
  -- NULL = no cap (owner decision open). When several caps apply, the lowest wins.
  per_investor_annual_cap numeric NULL,
  per_offering_cap numeric NULL,
  per_offering_cap_pct numeric NULL,
  created_by uuid NULL REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT eligibility_rules_institution_version_key UNIQUE (institution_id, version),
  CONSTRAINT eligibility_rules_version_positive CHECK (version >= 1),
  CONSTRAINT eligibility_rules_categories_check CHECK (
    allowed_categories <@ ARRAY['staff', 'faculty', 'student', 'alumni', 'affiliate', 'other']::text[]),
  CONSTRAINT eligibility_rules_min_kyc_check CHECK (min_kyc_status IN ('verified')),
  CONSTRAINT eligibility_rules_verifier_check CHECK (
    kyc_verifier IN ('manual_compliance', 'hr', 'provider')),
  CONSTRAINT eligibility_rules_annual_cap_check CHECK (
    per_investor_annual_cap IS NULL OR per_investor_annual_cap > 0),
  CONSTRAINT eligibility_rules_offering_cap_check CHECK (
    per_offering_cap IS NULL OR per_offering_cap > 0),
  CONSTRAINT eligibility_rules_offering_pct_check CHECK (
    per_offering_cap_pct IS NULL OR (per_offering_cap_pct > 0 AND per_offering_cap_pct <= 100))
);

CREATE OR REPLACE FUNCTION public.eligibility_rules_insert_only()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  -- Allow only the ON DELETE CASCADE from a removed institution.
  IF TG_OP = 'DELETE' AND NOT EXISTS (
    SELECT 1 FROM public.institutions i WHERE i.id = OLD.institution_id
  ) THEN
    RETURN OLD;
  END IF;
  RAISE EXCEPTION 'ELIGIBILITY_RULES_INSERT_ONLY: publish a new version instead'
    USING ERRCODE = 'check_violation';
END;
$function$;
ALTER FUNCTION public.eligibility_rules_insert_only() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.eligibility_rules_insert_only() FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.eligibility_rules_insert_only() IS
  'SECURITY-APPROVED trigger: eligibility_rules are insert-only (versioned); only institution cascade deletes pass.';

DROP TRIGGER IF EXISTS trg_eligibility_rules_insert_only ON public.eligibility_rules;
CREATE TRIGGER trg_eligibility_rules_insert_only
  BEFORE UPDATE OR DELETE ON public.eligibility_rules
  FOR EACH ROW EXECUTE FUNCTION public.eligibility_rules_insert_only();

-- ---------- conflict_declarations ----------
CREATE TABLE IF NOT EXISTS public.conflict_declarations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  institution_id uuid NOT NULL,
  user_id uuid NOT NULL,
  company_id uuid NULL REFERENCES public.companies(id) ON DELETE SET NULL,
  counterparty text NULL,
  relationship text NOT NULL,
  details text NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  withdrawn_at timestamptz NULL,
  CONSTRAINT conflict_declarations_member_fkey FOREIGN KEY (institution_id, user_id)
    REFERENCES public.institution_members (institution_id, user_id) ON DELETE CASCADE,
  CONSTRAINT conflict_declarations_relationship_check CHECK (
    relationship IN ('employee', 'founder', 'director', 'advisor', 'family', 'shareholder', 'supplier', 'other')),
  CONSTRAINT conflict_declarations_details_length CHECK (details IS NULL OR char_length(details) <= 2000),
  CONSTRAINT conflict_declarations_counterparty_length CHECK (
    counterparty IS NULL OR char_length(counterparty) <= 200),
  CONSTRAINT conflict_declarations_target CHECK (company_id IS NOT NULL OR counterparty IS NOT NULL)
);
CREATE INDEX IF NOT EXISTS conflict_declarations_inst_user_idx
  ON public.conflict_declarations (institution_id, user_id);

-- ---------- privileges + RLS (no anon; authenticated SELECT only) ----------
ALTER TABLE public.investor_profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.eligibility_rules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.conflict_declarations ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.investor_profiles FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.eligibility_rules FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.conflict_declarations FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.investor_profiles TO authenticated;
GRANT SELECT ON TABLE public.eligibility_rules TO authenticated;
GRANT SELECT ON TABLE public.conflict_declarations TO authenticated;
GRANT ALL ON TABLE public.investor_profiles TO service_role;
GRANT ALL ON TABLE public.eligibility_rules TO service_role;
GRANT ALL ON TABLE public.conflict_declarations TO service_role;

DROP POLICY IF EXISTS investor_profiles_self_read ON public.investor_profiles;
CREATE POLICY investor_profiles_self_read ON public.investor_profiles
  FOR SELECT TO authenticated
  USING (user_id = auth.uid() AND public.is_institution_member(institution_id));

DROP POLICY IF EXISTS eligibility_rules_member_read ON public.eligibility_rules;
CREATE POLICY eligibility_rules_member_read ON public.eligibility_rules
  FOR SELECT TO authenticated
  USING (public.is_institution_member(institution_id));

-- Own declarations only; compliance reads via a service_role RPC, never RLS.
DROP POLICY IF EXISTS conflict_declarations_self_read ON public.conflict_declarations;
CREATE POLICY conflict_declarations_self_read ON public.conflict_declarations
  FOR SELECT TO authenticated
  USING (user_id = auth.uid() AND public.is_institution_member(institution_id));

-- ---------- seeding: v1 rule per institution ----------
INSERT INTO public.eligibility_rules (institution_id, version)
SELECT i.id, 1 FROM public.institutions i
ON CONFLICT (institution_id, version) DO NOTHING;

CREATE OR REPLACE FUNCTION public.institutions_seed_eligibility_rule()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  INSERT INTO public.eligibility_rules (institution_id, version)
  VALUES (NEW.id, 1)
  ON CONFLICT (institution_id, version) DO NOTHING;
  RETURN NEW;
END;
$function$;
ALTER FUNCTION public.institutions_seed_eligibility_rule() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.institutions_seed_eligibility_rule() FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.institutions_seed_eligibility_rule() IS
  'SECURITY-APPROVED trigger: seeds placeholder eligibility rule v1 for a new institution (idempotent).';

DROP TRIGGER IF EXISTS trg_institutions_seed_eligibility_rule ON public.institutions;
CREATE TRIGGER trg_institutions_seed_eligibility_rule
  AFTER INSERT ON public.institutions
  FOR EACH ROW EXECUTE FUNCTION public.institutions_seed_eligibility_rule();

-- ---------- seeding: pending profile per membership ----------
INSERT INTO public.investor_profiles (institution_id, user_id)
SELECT m.institution_id, m.user_id FROM public.institution_members m
ON CONFLICT (institution_id, user_id) DO NOTHING;

CREATE OR REPLACE FUNCTION public.institution_members_seed_investor_profile()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  INSERT INTO public.investor_profiles (institution_id, user_id)
  VALUES (NEW.institution_id, NEW.user_id)
  ON CONFLICT (institution_id, user_id) DO NOTHING;
  RETURN NEW;
END;
$function$;
ALTER FUNCTION public.institution_members_seed_investor_profile() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.institution_members_seed_investor_profile() FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.institution_members_seed_investor_profile() IS
  'SECURITY-APPROVED trigger: creates a pending investor profile for each new institution membership (idempotent).';

DROP TRIGGER IF EXISTS trg_institution_members_seed_investor_profile ON public.institution_members;
CREATE TRIGGER trg_institution_members_seed_investor_profile
  AFTER INSERT ON public.institution_members
  FOR EACH ROW EXECUTE FUNCTION public.institution_members_seed_investor_profile();

-- ---------- self-check (tolerates leftover test data) ----------
DO $$
DECLARE n int;
BEGIN
  IF has_table_privilege('anon', 'public.investor_profiles', 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
     OR has_table_privilege('anon', 'public.eligibility_rules', 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
     OR has_table_privilege('anon', 'public.conflict_declarations', 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') THEN
    RAISE EXCEPTION 'INVESTOR_PROFILES_CHECK_FAILED: anon has a table privilege';
  END IF;
  IF has_table_privilege('authenticated', 'public.investor_profiles', 'INSERT,UPDATE,DELETE,TRUNCATE')
     OR has_table_privilege('authenticated', 'public.eligibility_rules', 'INSERT,UPDATE,DELETE,TRUNCATE')
     OR has_table_privilege('authenticated', 'public.conflict_declarations', 'INSERT,UPDATE,DELETE,TRUNCATE') THEN
    RAISE EXCEPTION 'INVESTOR_PROFILES_CHECK_FAILED: authenticated has a direct write privilege';
  END IF;
  SELECT count(*) INTO n FROM public.institutions i
  WHERE NOT EXISTS (SELECT 1 FROM public.eligibility_rules r WHERE r.institution_id = i.id);
  IF n > 0 THEN
    RAISE EXCEPTION 'INVESTOR_PROFILES_CHECK_FAILED: % institutions without an eligibility rule', n;
  END IF;
  SELECT count(*) INTO n FROM public.institution_members m
  WHERE NOT EXISTS (SELECT 1 FROM public.investor_profiles p
                    WHERE p.institution_id = m.institution_id AND p.user_id = m.user_id);
  IF n > 0 THEN
    RAISE EXCEPTION 'INVESTOR_PROFILES_CHECK_FAILED: % members without an investor profile', n;
  END IF;
END $$;
