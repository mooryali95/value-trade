-- Phase 2 (S3): institution Shariah settings + shariah_required flags.
-- Behavior-preserving: default institution is 'mandatory' and every existing
-- brand/submission is shariah_required = true. Nothing is granted to anon.

-- ---------- institution_shariah_settings ----------
CREATE TABLE IF NOT EXISTS public.institution_shariah_settings (
  institution_id uuid PRIMARY KEY REFERENCES public.institutions(id) ON DELETE CASCADE,
  mode text NOT NULL DEFAULT 'mandatory'
    CHECK (mode IN ('disabled', 'optional', 'mandatory')),
  default_required boolean NOT NULL DEFAULT true,
  thresholds jsonb NOT NULL DEFAULT '{}'::jsonb
    CHECK (jsonb_typeof(thresholds) = 'object'),
  rescreen_interval_months integer NOT NULL DEFAULT 12
    CHECK (rescreen_interval_months BETWEEN 1 AND 60),
  trading_effect text NOT NULL DEFAULT 'block_buys'
    CHECK (trading_effect IN ('block_buys', 'none')),
  updated_at timestamptz NOT NULL DEFAULT now(),
  updated_by uuid REFERENCES auth.users(id) ON DELETE SET NULL
);

INSERT INTO public.institution_shariah_settings (institution_id, mode, default_required, trading_effect)
VALUES ('00000000-0000-0000-0000-000000000001', 'mandatory', true, 'block_buys')
ON CONFLICT (institution_id) DO NOTHING;

REVOKE ALL ON public.institution_shariah_settings FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.institution_shariah_settings TO authenticated;
GRANT ALL ON public.institution_shariah_settings TO service_role;

ALTER TABLE public.institution_shariah_settings ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS institution_shariah_settings_select ON public.institution_shariah_settings;
CREATE POLICY institution_shariah_settings_select ON public.institution_shariah_settings
  FOR SELECT TO authenticated
  USING (public.is_institution_member(institution_id) OR public.has_role(auth.uid(), 'platform_admin'));

DROP POLICY IF EXISTS institution_shariah_settings_service ON public.institution_shariah_settings;
CREATE POLICY institution_shariah_settings_service ON public.institution_shariah_settings
  FOR ALL TO service_role USING (true) WITH CHECK (true);

COMMENT ON TABLE public.institution_shariah_settings IS
  'Phase 2: per-institution Shariah mode (disabled|optional|mandatory). Default institution is mandatory (pre-Phase-2 behavior).';

-- ---------- shariah_required (constant default: metadata-only ALTER) ----------
ALTER TABLE public.brands ADD COLUMN IF NOT EXISTS shariah_required boolean NOT NULL DEFAULT true;
ALTER TABLE public.product_submissions ADD COLUMN IF NOT EXISTS shariah_required boolean NOT NULL DEFAULT true;

-- API callers (anon/authenticated) cannot opt out of Shariah review.
-- Caller detection copied from product_submissions_guard (20261008030000):
-- current_setting('role'), never current_user. Named with zz_ so it fires
-- after trg_product_submissions_guard (same-event triggers fire alphabetically).
CREATE OR REPLACE FUNCTION public.product_submissions_shariah_required_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  IF COALESCE(current_setting('role', true), 'none') IN ('anon', 'authenticated') THEN
    NEW.shariah_required := true;
  END IF;
  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.product_submissions_shariah_required_guard() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_product_submissions_zz_shariah_required_guard ON public.product_submissions;
CREATE TRIGGER trg_product_submissions_zz_shariah_required_guard
  BEFORE INSERT ON public.product_submissions
  FOR EACH ROW EXECUTE FUNCTION public.product_submissions_shariah_required_guard();

-- ---------- self-check ----------
DO $$
DECLARE
  n int;
BEGIN
  IF has_table_privilege('anon', 'public.institution_shariah_settings', 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') THEN
    RAISE EXCEPTION 'SHARIAH_SETTINGS_CHECK_FAILED: anon has privilege on institution_shariah_settings';
  END IF;
  IF has_table_privilege('authenticated', 'public.institution_shariah_settings', 'INSERT,UPDATE,DELETE,TRUNCATE') THEN
    RAISE EXCEPTION 'SHARIAH_SETTINGS_CHECK_FAILED: authenticated can write institution_shariah_settings';
  END IF;
  IF has_function_privilege('anon', 'public.product_submissions_shariah_required_guard()', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.product_submissions_shariah_required_guard()', 'EXECUTE') THEN
    RAISE EXCEPTION 'SHARIAH_SETTINGS_CHECK_FAILED: API role can execute shariah_required guard';
  END IF;
  IF has_column_privilege('anon', 'public.brands', 'shariah_required', 'UPDATE')
     OR has_column_privilege('authenticated', 'public.brands', 'shariah_required', 'UPDATE') THEN
    RAISE EXCEPTION 'SHARIAH_SETTINGS_CHECK_FAILED: API role can update brands.shariah_required';
  END IF;

  SELECT count(*) INTO n FROM pg_policies
  WHERE schemaname = 'public' AND tablename = 'institution_shariah_settings'
    AND roles && ARRAY['public', 'anon']::name[];
  IF n > 0 THEN
    RAISE EXCEPTION 'SHARIAH_SETTINGS_CHECK_FAILED: % policies target anon/public', n;
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.institution_shariah_settings
                 WHERE institution_id = '00000000-0000-0000-0000-000000000001') THEN
    RAISE EXCEPTION 'SHARIAH_SETTINGS_CHECK_FAILED: default settings row missing';
  END IF;

  SELECT (SELECT count(*) FROM public.brands WHERE shariah_required IS NOT TRUE)
       + (SELECT count(*) FROM public.product_submissions WHERE shariah_required IS NOT TRUE)
    INTO n;
  IF n > 0 THEN
    RAISE EXCEPTION 'SHARIAH_SETTINGS_CHECK_FAILED: % rows with shariah_required=false', n;
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE NOT tgisinternal
                 AND tgname = 'trg_product_submissions_zz_shariah_required_guard'
                 AND tgrelid = 'public.product_submissions'::regclass) THEN
    RAISE EXCEPTION 'SHARIAH_SETTINGS_CHECK_FAILED: shariah_required guard trigger missing';
  END IF;
END $$;
