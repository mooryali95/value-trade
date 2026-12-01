-- Phase 3 (partial): eligibility function, compliance/admin RPCs and investor
-- self RPCs. Apply after 20261201090200.
--
-- * investor_eligibility(_uid,_inst): read-only verdict. NOT enforced on
--   trading in this phase (Phase 8 subscriptions will enforce it).
-- * Admin RPCs are service_role only; the server passes the verified user id
--   as _actor and every function re-checks it with _actor_can().
-- * Segregation of duties: an actor cannot change their own KYC/category.
-- * "Target not found" and "target in another institution" raise the same
--   generic TARGET_NOT_FOUND error.
-- * Audit metadata is PII-free: KYC notes and conflict details are never
--   copied into audit_log.

-- ---------- eligibility verdict ----------
CREATE OR REPLACE FUNCTION public.investor_eligibility(_uid uuid, _inst uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  _p public.investor_profiles%ROWTYPE;
  _r public.eligibility_rules%ROWTYPE;
  _reasons text[] := ARRAY[]::text[];
BEGIN
  IF _uid IS NULL OR _inst IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.institution_members m
    WHERE m.institution_id = _inst AND m.user_id = _uid
  ) THEN
    RETURN jsonb_build_object('eligible', false, 'code', 'NOT_ELIGIBLE',
                              'reasons', jsonb_build_array('NOT_MEMBER'),
                              'rule_version', NULL, 'caps', NULL);
  END IF;

  SELECT * INTO _r FROM public.eligibility_rules
   WHERE institution_id = _inst ORDER BY version DESC LIMIT 1;
  SELECT * INTO _p FROM public.investor_profiles
   WHERE institution_id = _inst AND user_id = _uid;

  IF NOT FOUND OR _p.kyc_status = 'pending' THEN
    -- No profile is treated as pending.
    _reasons := _reasons || 'KYC_PENDING'::text;
  ELSIF _p.kyc_status = 'rejected' THEN
    _reasons := _reasons || 'KYC_REJECTED'::text;
  ELSIF _p.kyc_status = 'expired'
     OR (_p.kyc_status = 'verified' AND (_p.kyc_expires_at IS NULL OR _p.kyc_expires_at <= now())) THEN
    _reasons := _reasons || 'KYC_EXPIRED'::text;
  END IF;

  IF _p.category IS NULL OR _r.id IS NULL
     OR NOT (_p.category = ANY (_r.allowed_categories)) THEN
    _reasons := _reasons || 'CATEGORY_NOT_ALLOWED'::text;
  END IF;

  RETURN jsonb_build_object(
    'eligible', cardinality(_reasons) = 0,
    'code', CASE WHEN cardinality(_reasons) = 0 THEN 'ELIGIBLE' ELSE 'NOT_ELIGIBLE' END,
    'reasons', to_jsonb(_reasons),
    'rule_version', _r.version,
    'caps', CASE WHEN _r.id IS NULL THEN NULL ELSE jsonb_build_object(
      'per_investor_annual_cap', _r.per_investor_annual_cap,
      'per_offering_cap', _r.per_offering_cap,
      'per_offering_cap_pct', _r.per_offering_cap_pct) END,
    'enforced', false);
END;
$function$;

-- ---------- self view ----------
CREATE OR REPLACE FUNCTION public.get_my_eligibility(_inst uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  _uid uuid := auth.uid();
BEGIN
  IF _uid IS NULL OR _inst IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.institution_members m
    WHERE m.institution_id = _inst AND m.user_id = _uid
  ) THEN
    RETURN jsonb_build_object('eligible', false, 'code', 'NOT_MEMBER');
  END IF;
  RETURN public.investor_eligibility(_uid, _inst);
END;
$function$;

-- ---------- internal: target must be in _inst (generic error) ----------
CREATE OR REPLACE FUNCTION public._assert_investor_target(_inst uuid, _user uuid)
RETURNS void
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF _user IS NULL OR _inst IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.institution_members m
    WHERE m.institution_id = _inst AND m.user_id = _user
  ) THEN
    RAISE EXCEPTION 'TARGET_NOT_FOUND';
  END IF;
END;
$function$;

-- ---------- admin: list profiles (no auth.users email) ----------
CREATE OR REPLACE FUNCTION public.admin_list_investor_profiles(_inst uuid, _actor uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF NOT public._actor_can(_actor, _inst, 'investor.list') THEN
    RAISE EXCEPTION 'FORBIDDEN';
  END IF;
  RETURN COALESCE((
    SELECT jsonb_agg(jsonb_build_object(
             'user_id', p.user_id, 'category', p.category, 'kyc_status', p.kyc_status,
             'kyc_expires_at', p.kyc_expires_at, 'verified_by', p.verified_by,
             'verified_at', p.verified_at, 'kyc_note', p.kyc_note,
             'updated_at', p.updated_at) ORDER BY p.updated_at DESC, p.user_id)
      FROM public.investor_profiles p
     WHERE p.institution_id = _inst), '[]'::jsonb);
END;
$function$;

-- ---------- admin: set KYC ----------
CREATE OR REPLACE FUNCTION public.admin_set_investor_kyc(
  _inst uuid, _actor uuid, _user uuid, _status text, _expires_at timestamptz, _note text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  _old text;
  _bypass boolean;
BEGIN
  IF NOT public._actor_can(_actor, _inst, 'kyc.verify') THEN
    RAISE EXCEPTION 'FORBIDDEN';
  END IF;
  IF _user = _actor THEN
    RAISE EXCEPTION 'SELF_ACTION_FORBIDDEN';
  END IF;
  PERFORM public._assert_investor_target(_inst, _user);
  IF _status IS NULL OR _status NOT IN ('pending', 'verified', 'rejected', 'expired') THEN
    RAISE EXCEPTION 'INVALID_KYC_STATUS';
  END IF;
  IF _status = 'verified' AND (_expires_at IS NULL OR _expires_at <= now()) THEN
    RAISE EXCEPTION 'KYC_EXPIRY_REQUIRED';
  END IF;
  IF _note IS NOT NULL AND char_length(_note) > 1000 THEN
    RAISE EXCEPTION 'NOTE_TOO_LONG';
  END IF;

  INSERT INTO public.investor_profiles (institution_id, user_id)
  VALUES (_inst, _user) ON CONFLICT (institution_id, user_id) DO NOTHING;
  SELECT kyc_status INTO _old FROM public.investor_profiles
   WHERE institution_id = _inst AND user_id = _user FOR UPDATE;

  UPDATE public.investor_profiles
     SET kyc_status = _status,
         kyc_expires_at = CASE WHEN _status = 'verified' THEN _expires_at ELSE kyc_expires_at END,
         verified_by = CASE WHEN _status = 'verified' THEN _actor ELSE verified_by END,
         verified_at = CASE WHEN _status = 'verified' THEN now() ELSE verified_at END,
         kyc_note = _note,
         updated_at = now()
   WHERE institution_id = _inst AND user_id = _user;

  _bypass := NOT EXISTS (SELECT 1 FROM public.institution_members m
                          WHERE m.institution_id = _inst AND m.user_id = _actor);
  INSERT INTO public.audit_log (actor_id, company_id, action, entity, entity_id, metadata)
  VALUES (_actor, NULL, 'investor.kyc_set', 'investor_profile', _inst::text || ':' || _user::text,
          jsonb_build_object('institution_id', _inst, 'user_id', _user, 'actor_id', _actor,
                             'old_status', _old, 'new_status', _status,
                             'expires_at', CASE WHEN _status = 'verified' THEN _expires_at END,
                             'platform_admin_bypass', _bypass));
  RETURN jsonb_build_object('ok', true, 'kyc_status', _status);
END;
$function$;

-- ---------- admin: set category ----------
CREATE OR REPLACE FUNCTION public.admin_set_investor_category(
  _inst uuid, _actor uuid, _user uuid, _category text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  _old text;
  _bypass boolean;
BEGIN
  IF NOT public._actor_can(_actor, _inst, 'investor.set_category') THEN
    RAISE EXCEPTION 'FORBIDDEN';
  END IF;
  IF _user = _actor THEN
    RAISE EXCEPTION 'SELF_ACTION_FORBIDDEN';
  END IF;
  PERFORM public._assert_investor_target(_inst, _user);
  IF _category IS NOT NULL
     AND _category NOT IN ('staff', 'faculty', 'student', 'alumni', 'affiliate', 'other') THEN
    RAISE EXCEPTION 'INVALID_CATEGORY';
  END IF;

  INSERT INTO public.investor_profiles (institution_id, user_id)
  VALUES (_inst, _user) ON CONFLICT (institution_id, user_id) DO NOTHING;
  SELECT category INTO _old FROM public.investor_profiles
   WHERE institution_id = _inst AND user_id = _user FOR UPDATE;
  UPDATE public.investor_profiles SET category = _category, updated_at = now()
   WHERE institution_id = _inst AND user_id = _user;

  _bypass := NOT EXISTS (SELECT 1 FROM public.institution_members m
                          WHERE m.institution_id = _inst AND m.user_id = _actor);
  INSERT INTO public.audit_log (actor_id, company_id, action, entity, entity_id, metadata)
  VALUES (_actor, NULL, 'investor.category_set', 'investor_profile', _inst::text || ':' || _user::text,
          jsonb_build_object('institution_id', _inst, 'user_id', _user, 'actor_id', _actor,
                             'old_category', _old, 'new_category', _category,
                             'platform_admin_bypass', _bypass));
  RETURN jsonb_build_object('ok', true, 'category', _category);
END;
$function$;

-- ---------- admin: rules ----------
CREATE OR REPLACE FUNCTION public.admin_get_eligibility_rules(_inst uuid, _actor uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF NOT public._actor_can(_actor, _inst, 'eligibility_rules.view') THEN
    RAISE EXCEPTION 'FORBIDDEN';
  END IF;
  RETURN COALESCE((
    SELECT jsonb_agg(jsonb_build_object(
             'id', r.id, 'version', r.version, 'allowed_categories', to_jsonb(r.allowed_categories),
             'min_kyc_status', r.min_kyc_status, 'kyc_verifier', r.kyc_verifier,
             'per_investor_annual_cap', r.per_investor_annual_cap,
             'per_offering_cap', r.per_offering_cap,
             'per_offering_cap_pct', r.per_offering_cap_pct,
             'created_by', r.created_by, 'created_at', r.created_at) ORDER BY r.version DESC)
      FROM public.eligibility_rules r WHERE r.institution_id = _inst), '[]'::jsonb);
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_publish_eligibility_rule(
  _inst uuid, _actor uuid, _allowed_categories text[], _min_kyc_status text,
  _kyc_verifier text, _per_investor_annual_cap numeric, _per_offering_cap numeric,
  _per_offering_cap_pct numeric)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  _v integer;
  _id uuid;
  _bypass boolean;
BEGIN
  IF NOT public._actor_can(_actor, _inst, 'eligibility_rules.publish') THEN
    RAISE EXCEPTION 'FORBIDDEN';
  END IF;
  -- Serialize publishers for this institution, then take the next version.
  PERFORM 1 FROM public.institutions WHERE id = _inst FOR UPDATE;
  SELECT COALESCE(max(version), 0) + 1 INTO _v
    FROM public.eligibility_rules WHERE institution_id = _inst;

  -- CHECK constraints validate values (categories, caps, pct, verifier).
  INSERT INTO public.eligibility_rules (
    institution_id, version, allowed_categories, min_kyc_status, kyc_verifier,
    per_investor_annual_cap, per_offering_cap, per_offering_cap_pct, created_by)
  VALUES (
    _inst, _v,
    COALESCE(_allowed_categories, ARRAY['staff', 'faculty', 'student', 'alumni', 'affiliate', 'other']::text[]),
    COALESCE(_min_kyc_status, 'verified'), COALESCE(_kyc_verifier, 'manual_compliance'),
    _per_investor_annual_cap, _per_offering_cap, _per_offering_cap_pct, _actor)
  RETURNING id INTO _id;

  _bypass := NOT EXISTS (SELECT 1 FROM public.institution_members m
                          WHERE m.institution_id = _inst AND m.user_id = _actor);
  INSERT INTO public.audit_log (actor_id, company_id, action, entity, entity_id, metadata)
  VALUES (_actor, NULL, 'eligibility_rule.publish', 'eligibility_rule', _id::text,
          jsonb_build_object('institution_id', _inst, 'actor_id', _actor, 'version', _v,
                             'allowed_categories', to_jsonb(COALESCE(_allowed_categories,
                               ARRAY['staff', 'faculty', 'student', 'alumni', 'affiliate', 'other']::text[])),
                             'per_investor_annual_cap', _per_investor_annual_cap,
                             'per_offering_cap', _per_offering_cap,
                             'per_offering_cap_pct', _per_offering_cap_pct,
                             'platform_admin_bypass', _bypass));
  RETURN jsonb_build_object('ok', true, 'id', _id, 'version', _v);
END;
$function$;

-- ---------- admin: conflicts ----------
CREATE OR REPLACE FUNCTION public.admin_list_conflict_declarations(_inst uuid, _actor uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF NOT public._actor_can(_actor, _inst, 'conflict.view') THEN
    RAISE EXCEPTION 'FORBIDDEN';
  END IF;
  RETURN COALESCE((
    SELECT jsonb_agg(jsonb_build_object(
             'id', c.id, 'user_id', c.user_id, 'company_id', c.company_id,
             'counterparty', c.counterparty, 'relationship', c.relationship,
             'details', c.details, 'created_at', c.created_at,
             'withdrawn_at', c.withdrawn_at) ORDER BY c.created_at DESC)
      FROM public.conflict_declarations c WHERE c.institution_id = _inst), '[]'::jsonb);
END;
$function$;

-- ---------- self: declare / withdraw conflicts ----------
CREATE OR REPLACE FUNCTION public.declare_conflict(
  _inst uuid, _company uuid, _counterparty text, _relationship text, _details text)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  _uid uuid := auth.uid();
  _id uuid;
BEGIN
  IF _uid IS NULL OR _inst IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.institution_members m
    WHERE m.institution_id = _inst AND m.user_id = _uid
  ) THEN
    RAISE EXCEPTION 'FORBIDDEN';
  END IF;
  IF _company IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.companies c WHERE c.id = _company AND c.institution_id = _inst
  ) THEN
    RAISE EXCEPTION 'TARGET_NOT_FOUND';
  END IF;
  INSERT INTO public.conflict_declarations (
    institution_id, user_id, company_id, counterparty, relationship, details)
  VALUES (_inst, _uid, _company, NULLIF(btrim(_counterparty), ''), _relationship,
          NULLIF(btrim(_details), ''))
  RETURNING id INTO _id;
  RETURN _id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.withdraw_conflict(_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  _uid uuid := auth.uid();
BEGIN
  IF _uid IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN';
  END IF;
  UPDATE public.conflict_declarations c
     SET withdrawn_at = now()
   WHERE c.id = _id AND c.user_id = _uid AND c.withdrawn_at IS NULL
     AND public.is_institution_member(c.institution_id);
  IF NOT FOUND THEN
    RAISE EXCEPTION 'TARGET_NOT_FOUND';
  END IF;
  RETURN true;
END;
$function$;

-- ---------- lockdown ----------
DO $$
DECLARE
  fn text;
BEGIN
  FOREACH fn IN ARRAY ARRAY[
    'public.investor_eligibility(uuid,uuid)',
    'public._assert_investor_target(uuid,uuid)',
    'public.admin_list_investor_profiles(uuid,uuid)',
    'public.admin_set_investor_kyc(uuid,uuid,uuid,text,timestamptz,text)',
    'public.admin_set_investor_category(uuid,uuid,uuid,text)',
    'public.admin_get_eligibility_rules(uuid,uuid)',
    'public.admin_publish_eligibility_rule(uuid,uuid,text[],text,text,numeric,numeric,numeric)',
    'public.admin_list_conflict_declarations(uuid,uuid)'
  ] LOOP
    EXECUTE format('ALTER FUNCTION %s OWNER TO postgres', fn);
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', fn);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', fn);
    EXECUTE format('COMMENT ON FUNCTION %s IS %L', fn,
      'SECURITY-APPROVED: service_role only; actor re-checked with _actor_can(); writes audited in audit_log in the same transaction with PII-free metadata.');
  END LOOP;
  FOREACH fn IN ARRAY ARRAY[
    'public.get_my_eligibility(uuid)',
    'public.declare_conflict(uuid,uuid,text,text,text)',
    'public.withdraw_conflict(uuid)'
  ] LOOP
    EXECUTE format('ALTER FUNCTION %s OWNER TO postgres', fn);
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', fn);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated, service_role', fn);
    EXECUTE format('COMMENT ON FUNCTION %s IS %L', fn,
      'SECURITY-APPROVED authenticated: forces auth.uid() and institution membership; no cross-user or cross-institution access.');
  END LOOP;
END $$;

-- ---------- self-check ----------
DO $$
DECLARE
  fn text;
BEGIN
  FOREACH fn IN ARRAY ARRAY[
    'public.investor_eligibility(uuid,uuid)',
    'public._assert_investor_target(uuid,uuid)',
    'public.admin_list_investor_profiles(uuid,uuid)',
    'public.admin_set_investor_kyc(uuid,uuid,uuid,text,timestamptz,text)',
    'public.admin_set_investor_category(uuid,uuid,uuid,text)',
    'public.admin_get_eligibility_rules(uuid,uuid)',
    'public.admin_publish_eligibility_rule(uuid,uuid,text[],text,text,numeric,numeric,numeric)',
    'public.admin_list_conflict_declarations(uuid,uuid)',
    'public.get_my_eligibility(uuid)',
    'public.declare_conflict(uuid,uuid,text,text,text)',
    'public.withdraw_conflict(uuid)'
  ] LOOP
    IF to_regprocedure(fn) IS NULL THEN
      RAISE EXCEPTION 'ELIGIBILITY_RPC_CHECK_FAILED: % missing', fn;
    END IF;
    IF has_function_privilege('anon', fn, 'EXECUTE') THEN
      RAISE EXCEPTION 'ELIGIBILITY_RPC_CHECK_FAILED: anon can execute %', fn;
    END IF;
    IF NOT has_function_privilege('service_role', fn, 'EXECUTE') THEN
      RAISE EXCEPTION 'ELIGIBILITY_RPC_CHECK_FAILED: service_role cannot execute %', fn;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.oid = to_regprocedure(fn) AND p.prosecdef
                    AND p.proconfig @> ARRAY['search_path=public, pg_temp']::text[]) THEN
      RAISE EXCEPTION 'ELIGIBILITY_RPC_CHECK_FAILED: % not SECURITY DEFINER with pinned search_path', fn;
    END IF;
  END LOOP;
  FOREACH fn IN ARRAY ARRAY[
    'public.investor_eligibility(uuid,uuid)',
    'public._assert_investor_target(uuid,uuid)',
    'public.admin_list_investor_profiles(uuid,uuid)',
    'public.admin_set_investor_kyc(uuid,uuid,uuid,text,timestamptz,text)',
    'public.admin_set_investor_category(uuid,uuid,uuid,text)',
    'public.admin_get_eligibility_rules(uuid,uuid)',
    'public.admin_publish_eligibility_rule(uuid,uuid,text[],text,text,numeric,numeric,numeric)',
    'public.admin_list_conflict_declarations(uuid,uuid)'
  ] LOOP
    IF has_function_privilege('authenticated', fn, 'EXECUTE') THEN
      RAISE EXCEPTION 'ELIGIBILITY_RPC_CHECK_FAILED: authenticated can execute %', fn;
    END IF;
  END LOOP;
END $$;
