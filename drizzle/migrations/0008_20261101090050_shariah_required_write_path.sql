-- Phase 2 slice 2 (S1b): shariah_required write path.
-- 1) product_submissions_shariah_required_guard() (same name, same zz_ trigger)
--    now derives the value for anon/authenticated callers from the submitting
--    company's institution settings:
--      mandatory (or no settings row) -> true
--      optional                       -> the client's value
--      disabled                       -> true (the gate already returns
--                                        not_applicable from the mode)
-- 2) approve_listing: copied from 20261020090300 (same signature, defaults,
--    REVOKE/GRANT); only change: brands.shariah_required is synced from the
--    submission after the brand lock and before the Shariah gate check.
-- Under mandatory (the default institution) behavior is identical.

CREATE OR REPLACE FUNCTION public.product_submissions_shariah_required_guard()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  _mode text;
BEGIN
  IF COALESCE(current_setting('role', true), 'none') IN ('anon', 'authenticated') THEN
    SELECT s.mode INTO _mode
      FROM (SELECT 1) one
      LEFT JOIN public.companies c ON c.id = NEW.company_id
      LEFT JOIN public.institution_shariah_settings s
        ON s.institution_id = COALESCE(c.institution_id, '00000000-0000-0000-0000-000000000001'::uuid);
    IF COALESCE(_mode, 'mandatory') = 'optional' THEN
      NEW.shariah_required := COALESCE(NEW.shariah_required, true);
    ELSE
      NEW.shariah_required := true;
    END IF;
  END IF;
  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.product_submissions_shariah_required_guard() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_product_submissions_zz_shariah_required_guard ON public.product_submissions;
CREATE TRIGGER trg_product_submissions_zz_shariah_required_guard
  BEFORE INSERT ON public.product_submissions
  FOR EACH ROW EXECUTE FUNCTION public.product_submissions_shariah_required_guard();

CREATE OR REPLACE FUNCTION public.approve_listing(
  _submission_id uuid,
  _actor_id uuid,
  _reference_price numeric,
  _holder_id uuid DEFAULT NULL,
  _qty numeric DEFAULT NULL,
  _issue_price numeric DEFAULT NULL,
  _note text DEFAULT NULL
)
RETURNS TABLE (
  submission_id uuid,
  symbol text,
  brand_id uuid,
  reference_price numeric,
  published boolean,
  issuance_id uuid
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
#variable_conflict use_column
DECLARE
  _sub public.product_submissions;
  _brand public.brands;
  _ruling text;
  _issuance uuid;
BEGIN
  IF _actor_id IS NULL OR NOT public.has_role(_actor_id, 'platform_admin') THEN
    RAISE EXCEPTION 'FORBIDDEN_ADMIN_REQUIRED';
  END IF;
  IF _reference_price IS NULL OR _reference_price = 'NaN'::numeric THEN RAISE EXCEPTION 'INVALID_PRICE'; END IF;
  IF (_holder_id IS NULL) <> (_qty IS NULL) THEN RAISE EXCEPTION 'INVALID_INPUT'; END IF;

  SELECT * INTO _sub FROM public.product_submissions s WHERE s.id = _submission_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'SUBMISSION_NOT_FOUND'; END IF;
  IF _sub.status <> 'approved' THEN RAISE EXCEPTION 'SUBMISSION_NOT_APPROVED'; END IF;

  SELECT * INTO _brand FROM public.brands b
   WHERE b.source_submission_id = _sub.id AND b.company_id = _sub.company_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'INSTRUMENT_NOT_FOUND'; END IF;

  -- Lock order of every engine path: the holder first, then the symbol.
  IF _holder_id IS NOT NULL THEN
    PERFORM pg_advisory_xact_lock(4242, hashtext(_holder_id::text));
  END IF;
  PERFORM pg_advisory_xact_lock(hashtext('match:' || _brand.symbol));
  SELECT * INTO _brand FROM public.brands b WHERE b.id = _brand.id FOR UPDATE;

  -- Carry the submission's Shariah choice (validated by the insert guard
  -- against the institution mode) onto the brand before the gate check.
  IF _brand.shariah_required IS DISTINCT FROM _sub.shariah_required THEN
    UPDATE public.brands b SET shariah_required = _sub.shariah_required WHERE b.id = _brand.id;
    _brand.shariah_required := _sub.shariah_required;
  END IF;

  -- Listing needs the Shariah reviewer's 'halal' ruling in force.
  _ruling := public.shariah_gate(_brand.id);
  IF _ruling = 'required_missing' THEN RAISE EXCEPTION 'SHARIAH_RULING_REQUIRED'; END IF;
  IF _ruling IN ('non_compliant', 'reviewing') THEN RAISE EXCEPTION 'SHARIAH_NOT_HALAL'; END IF;

  -- The reference price (brands_reference_price_rules raises INVALID_PRICE
  -- for anything off the 0.01 tick or outside 0.05 .. 1,000,000,000).
  IF _brand.reference_price IS DISTINCT FROM _reference_price THEN
    UPDATE public.brands b SET reference_price = _reference_price WHERE b.id = _brand.id;
    INSERT INTO public.audit_log (actor_id, company_id, action, entity, entity_id, metadata)
    VALUES (_actor_id, _brand.company_id, 'brand.reference_price', 'brands', _brand.id::text,
            jsonb_build_object('symbol', _brand.symbol, 'from', _brand.reference_price, 'to', _reference_price,
                               'submissionId', _sub.id));
  END IF;

  -- Listing (ruling and price checks, audit row, same transaction).
  PERFORM 1 FROM public.set_instrument_published(_brand.symbol, true, _actor_id);

  -- First allocation (primary issuance at the issue price, by default the
  -- reference price).
  IF _holder_id IS NOT NULL THEN
    _issuance := public.issue_units(_actor_id, _holder_id, _brand.symbol, _qty,
                                    COALESCE(_issue_price, _reference_price),
                                    COALESCE(NULLIF(btrim(COALESCE(_note, '')), ''), 'Initial allocation at listing'));
  END IF;

  PERFORM set_config('app.submission_control', 'on', true);
  UPDATE public.product_submissions s
     SET status = 'listed', listing_decided_by = _actor_id, listing_decided_at = now()
   WHERE s.id = _sub.id;
  PERFORM set_config('app.submission_control', 'off', true);

  INSERT INTO public.audit_log (actor_id, company_id, action, entity, entity_id, metadata)
  VALUES (_actor_id, _sub.company_id, 'submission.list', 'product_submissions', _sub.id::text,
          jsonb_build_object('symbol', _brand.symbol, 'referencePrice', _reference_price,
                             'issuanceId', _issuance, 'holderId', _holder_id, 'qty', _qty));

  RETURN QUERY SELECT _sub.id, _brand.symbol, _brand.id, _reference_price, true, _issuance;
END;
$$;

REVOKE ALL ON FUNCTION public.approve_listing(uuid, uuid, numeric, uuid, numeric, numeric, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.approve_listing(uuid, uuid, numeric, uuid, numeric, numeric, text) TO service_role;

-- ---------- self-check ----------
DO $$
DECLARE
  fn text;
  n integer;
BEGIN
  FOREACH fn IN ARRAY ARRAY[
    'public.product_submissions_shariah_required_guard()',
    'public.approve_listing(uuid, uuid, numeric, uuid, numeric, numeric, text)'
  ] LOOP
    IF to_regprocedure(fn) IS NULL THEN RAISE EXCEPTION 'S1b: % missing', fn; END IF;
    IF NOT (SELECT prosecdef FROM pg_proc WHERE oid = to_regprocedure(fn)) THEN
      RAISE EXCEPTION 'S1b: % is not SECURITY DEFINER', fn;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_proc WHERE oid = to_regprocedure(fn)
                   AND proconfig IS NOT NULL
                   AND EXISTS (SELECT 1 FROM unnest(proconfig) c WHERE c LIKE 'search_path=%')) THEN
      RAISE EXCEPTION 'S1b: % has no pinned search_path', fn;
    END IF;
    IF has_function_privilege('anon', fn, 'EXECUTE')
       OR has_function_privilege('authenticated', fn, 'EXECUTE') THEN
      RAISE EXCEPTION 'S1b: anon/authenticated can execute %', fn;
    END IF;
  END LOOP;

  IF (SELECT prosrc FROM pg_proc WHERE oid = to_regprocedure('public.approve_listing(uuid, uuid, numeric, uuid, numeric, numeric, text)'))
     !~ 'shariah_gate' THEN
    RAISE EXCEPTION 'S1b: approve_listing does not call the Shariah gate';
  END IF;
  SELECT count(*) INTO n FROM pg_proc p JOIN pg_namespace ns ON ns.oid = p.pronamespace
   WHERE ns.nspname = 'public' AND p.proname = 'approve_listing';
  IF n <> 1 THEN RAISE EXCEPTION 'S1b: expected 1 approve_listing overload, found %', n; END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE NOT tgisinternal
                  AND tgname = 'trg_product_submissions_zz_shariah_required_guard'
                 AND tgrelid = 'public.product_submissions'::regclass) THEN
    RAISE EXCEPTION 'S1b: shariah_required guard trigger missing';
  END IF;

  -- Under mandatory institutions no row may opt out.
  SELECT (SELECT count(*) FROM public.brands b
            LEFT JOIN public.companies c ON c.id = b.company_id
            LEFT JOIN public.institution_shariah_settings s
              ON s.institution_id = COALESCE(c.institution_id, '00000000-0000-0000-0000-000000000001'::uuid)
            WHERE b.shariah_required IS NOT TRUE AND COALESCE(s.mode, 'mandatory') = 'mandatory')
       + (SELECT count(*) FROM public.product_submissions p
            LEFT JOIN public.companies c ON c.id = p.company_id
            LEFT JOIN public.institution_shariah_settings s
              ON s.institution_id = COALESCE(c.institution_id, '00000000-0000-0000-0000-000000000001'::uuid)
           WHERE p.shariah_required IS NOT TRUE AND COALESCE(s.mode, 'mandatory') = 'mandatory')
    INTO n;
  IF n > 0 THEN
    RAISE EXCEPTION 'S1b: % mandatory-institution rows with shariah_required=false', n;
  END IF;
END;
$$;