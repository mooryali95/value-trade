-- ============================================================================
-- Phase 2 / slice 2 (S3): audited institution admin RPCs.
--
-- All functions are SECURITY DEFINER, SET search_path = public, and EXECUTE is
-- granted to service_role ONLY (never anon/authenticated). The server
-- functions (src/lib/admin/institution.functions.ts) verify the caller first
-- and pass the verified user id as _actor_id; every function re-checks it.
--
--   _actor_can_admin_institution(actor, institution)   platform_admin or institution admin
--   admin_list_my_institutions(actor)                  institutions the actor may administer
--   admin_get_institution(institution, actor)          names + Shariah settings
--   admin_update_institution(...)                      names; audited
--   admin_update_institution_shariah_settings(...)     Shariah settings; audited
--   admin_update_institution_settings(...)            names + settings in one call; audited
--   get_my_institution_shariah_policy(actor)           the actor's effective policy
--
-- Each write and its audit_log insert happen in the same function body (same
-- transaction); a no-op change skips both. Maker-checker is not required yet.
-- New functions only; no existing object is changed. Idempotent.
-- Requires 20261020090000 and 20261020090100.
-- ============================================================================

CREATE OR REPLACE FUNCTION public._actor_can_admin_institution(_actor_id uuid, _institution_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  SELECT _actor_id IS NOT NULL AND _institution_id IS NOT NULL AND (
    EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = _actor_id AND role = 'platform_admin')
    OR EXISTS (SELECT 1 FROM public.institution_members
                WHERE institution_id = _institution_id AND user_id = _actor_id AND role = 'admin'));
$function$;

CREATE OR REPLACE FUNCTION public.admin_list_my_institutions(_actor_id uuid)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  SELECT COALESCE(jsonb_agg(jsonb_build_object(
           'id', i.id, 'slug', i.slug, 'name_ar', i.name_ar, 'name_en', i.name_en)
           ORDER BY i.created_at, i.id), '[]'::jsonb)
    FROM public.institutions i
   WHERE public._actor_can_admin_institution(_actor_id, i.id);
$function$;

CREATE OR REPLACE FUNCTION public.admin_get_institution(_institution_id uuid, _actor_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  _r jsonb;
BEGIN
  IF NOT public._actor_can_admin_institution(_actor_id, _institution_id) THEN
    RAISE EXCEPTION 'FORBIDDEN';
  END IF;
  SELECT jsonb_build_object(
           'id', i.id, 'slug', i.slug, 'name_ar', i.name_ar, 'name_en', i.name_en,
           'mode', COALESCE(s.mode, 'mandatory'),
           'default_required', COALESCE(s.default_required, true),
           'rescreen_interval_months', COALESCE(s.rescreen_interval_months, 12),
           'trading_effect', COALESCE(s.trading_effect, 'block_buys'),
           'settings_updated_at', s.updated_at)
    INTO _r
    FROM public.institutions i
    LEFT JOIN public.institution_shariah_settings s ON s.institution_id = i.id
   WHERE i.id = _institution_id;
  IF _r IS NULL THEN
    RAISE EXCEPTION 'INSTITUTION_NOT_FOUND';
  END IF;
  RETURN _r;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_update_institution(
  _institution_id uuid, _actor_id uuid, _name_ar text, _name_en text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  _before jsonb;
  _after jsonb;
BEGIN
  IF NOT public._actor_can_admin_institution(_actor_id, _institution_id) THEN
    RAISE EXCEPTION 'FORBIDDEN';
  END IF;
  IF _name_ar IS NULL OR _name_en IS NULL
     OR length(btrim(_name_ar)) = 0 OR length(btrim(_name_en)) = 0
     OR length(_name_ar) > 160 OR length(_name_en) > 160 THEN
    RAISE EXCEPTION 'INVALID_NAME';
  END IF;
  SELECT jsonb_build_object('name_ar', name_ar, 'name_en', name_en) INTO _before
    FROM public.institutions WHERE id = _institution_id FOR UPDATE;
  IF _before IS NULL THEN
    RAISE EXCEPTION 'INSTITUTION_NOT_FOUND';
  END IF;
  _after := jsonb_build_object('name_ar', btrim(_name_ar), 'name_en', btrim(_name_en));
  IF _after = _before THEN
    RETURN _after || jsonb_build_object('changed', false);
  END IF;
  UPDATE public.institutions
     SET name_ar = btrim(_name_ar), name_en = btrim(_name_en), updated_at = now()
   WHERE id = _institution_id;
  INSERT INTO public.audit_log (actor_id, company_id, action, entity, entity_id, metadata)
  VALUES (_actor_id, NULL, 'institution.update', 'institution', _institution_id::text,
          jsonb_build_object('before', _before, 'after', _after));
  RETURN _after || jsonb_build_object('changed', true);
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_update_institution_shariah_settings(
  _institution_id uuid, _actor_id uuid, _mode text, _default_required boolean,
  _rescreen_interval_months integer, _trading_effect text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  _before jsonb;
  _after jsonb;
BEGIN
  IF NOT public._actor_can_admin_institution(_actor_id, _institution_id) THEN
    RAISE EXCEPTION 'FORBIDDEN';
  END IF;
  IF _mode IS NULL OR _mode NOT IN ('disabled', 'optional', 'mandatory') THEN
    RAISE EXCEPTION 'INVALID_MODE';
  END IF;
  IF _default_required IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT';
  END IF;
  IF _rescreen_interval_months IS NULL OR _rescreen_interval_months NOT BETWEEN 1 AND 60 THEN
    RAISE EXCEPTION 'INVALID_INTERVAL';
  END IF;
  IF _trading_effect IS NULL OR _trading_effect NOT IN ('block_buys', 'none') THEN
    RAISE EXCEPTION 'INVALID_TRADING_EFFECT';
  END IF;
  PERFORM 1 FROM public.institutions WHERE id = _institution_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'INSTITUTION_NOT_FOUND';
  END IF;
  SELECT jsonb_build_object('mode', s.mode, 'default_required', s.default_required,
           'rescreen_interval_months', s.rescreen_interval_months, 'trading_effect', s.trading_effect)
    INTO _before
    FROM public.institution_shariah_settings s WHERE s.institution_id = _institution_id;
  _after := jsonb_build_object('mode', _mode, 'default_required', _default_required,
           'rescreen_interval_months', _rescreen_interval_months, 'trading_effect', _trading_effect);
  IF _before IS NOT NULL AND _after = _before THEN
    RETURN _after || jsonb_build_object('changed', false);
  END IF;
  INSERT INTO public.institution_shariah_settings AS s
         (institution_id, mode, default_required, rescreen_interval_months, trading_effect, updated_at, updated_by)
  VALUES (_institution_id, _mode, _default_required, _rescreen_interval_months, _trading_effect, now(), _actor_id)
  ON CONFLICT (institution_id) DO UPDATE
     SET mode = EXCLUDED.mode,
         default_required = EXCLUDED.default_required,
         rescreen_interval_months = EXCLUDED.rescreen_interval_months,
         trading_effect = EXCLUDED.trading_effect,
         updated_at = now(),
         updated_by = _actor_id;
  INSERT INTO public.audit_log (actor_id, company_id, action, entity, entity_id, metadata)
  VALUES (_actor_id, NULL, 'institution.shariah_settings_update', 'institution', _institution_id::text,
          jsonb_build_object('before', _before, 'after', _after));
  RETURN _after || jsonb_build_object('changed', true);
END;
$function$;

-- Effective policy for a user: the institution of their first company
-- membership, else their first institution membership, else the default.
CREATE OR REPLACE FUNCTION public.get_my_institution_shariah_policy(_actor_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  _inst uuid;
  _r jsonb;
BEGIN
  IF _actor_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT';
  END IF;
  SELECT COALESCE(c.institution_id, public.default_institution_id()) INTO _inst
    FROM public.company_members cm JOIN public.companies c ON c.id = cm.company_id
   WHERE cm.user_id = _actor_id
   ORDER BY cm.joined_at, c.id LIMIT 1;
  IF _inst IS NULL THEN
    SELECT institution_id INTO _inst FROM public.institution_members
     WHERE user_id = _actor_id ORDER BY created_at, institution_id LIMIT 1;
  END IF;
  _inst := COALESCE(_inst, public.default_institution_id());
  SELECT jsonb_build_object(
           'institution_id', _inst,
           'mode', COALESCE(s.mode, 'mandatory'),
           'default_required', COALESCE(s.default_required, true),
           'rescreen_interval_months', COALESCE(s.rescreen_interval_months, 12),
           'trading_effect', COALESCE(s.trading_effect, 'block_buys'))
 closer    INTO _r
    FROM (SELECT _inst AS id) x
    LEFT JOIN public.institution_shariah_settings s ON s.institution_id = x.id;
  RETURN _r;
END;
$function$;

CREATE OR REPLACE FUNCTION public.admin_update_institution_settings(
  _institution_id uuid,
  _actor_id uuid,
  _name_ar text,
  _name_en text,
  _mode text,
  _default_required boolean,
  _rescreen_interval_months integer,
  _trading_effect text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  _before jsonb;
  _after jsonb;
BEGIN
  IF _institution_id IS NULL OR _actor_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT';
  END IF;
  IF NOT (
    EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = _actor_id AND role = 'platform_admin')
    OR EXISTS (SELECT 1 FROM public.institution_members
                WHERE institution_id = _institution_id AND user_id = _actor_id AND role = 'admin')
  ) THEN
    RAISE EXCEPTION 'FORBIDDEN';
  END IF;
  IF _name_ar IS NULL OR _name_en IS NULL
     OR length(btrim(_name_ar)) = 0 OR length(btrim(_name_en)) = 0
     OR length(_name_ar) > 160 OR length(_name_en) > 160 THEN
    RAISE EXCEPTION 'INVALID_NAME';
  END IF;
  IF _mode IS NULL OR _mode NOT IN ('disabled', 'optional', 'mandatory') THEN
    RAISE EXCEPTION 'INVALID_MODE';
  END IF;
  IF _rescreen_interval_months IS NULL OR _rescreen_interval_months NOT BETWEEN 1 AND 60 THEN
    RAISE EXCEPTION 'INVALID_INTERVAL';
  END IF;
  IF _trading_effect IS NULL OR _trading_effect NOT IN ('block_buys', 'none') THEN
    RAISE EXCEPTION 'INVALID_TRADING_EFFECT';
  END IF;
  IF _default_required IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT';
  END IF;

  SELECT jsonb_build_object(
           'name_ar', i.name_ar, 'name_en', i.name_en,
           'mode', s.mode, 'default_required', s.default_required,
           'rescreen_interval_months', s.rescreen_interval_months,
           'trading_effect', s.trading_effect)
    INTO _before
    FROM public.institutions i
    LEFT JOIN public.institution_shariah_settings s ON s.institution_id = i.id
   WHERE i.id = _institution_id
   FOR UPDATE OF i;
  IF _before IS NULL THEN
    RAISE EXCEPTION 'INSTITUTION_NOT_FOUND';
  END IF;

  _after := jsonb_build_object(
    'name_ar', btrim(_name_ar), 'name_en', btrim(_name_en),
    'mode', _mode, 'default_required', _default_required,
    'rescreen_interval_months', _rescreen_interval_months,
    'trading_effect', _trading_effect);
  IF _after = _before THEN
    RETURN _after; -- no-op: no write, no audit row
  END IF;

  UPDATE public.institutions
     SET name_ar = btrim(_name_ar), name_en = btrim(_name_en), updated_at = now()
   WHERE id = _institution_id;

  INSERT INTO public.institution_shariah_settings AS s
         (institution_id, mode, default_required, rescreen_interval_months, trading_effect, updated_at, updated_by)
  VALUES (_institution_id, _mode, _default_required, _rescreen_interval_months, _trading_effect, now(), _actor_id)
  ON CONFLICT (institution_id) DO UPDATE
     SET mode = EXCLUDED.mode,
         default_required = EXCLUDED.default_required,
         rescreen_interval_months = EXCLUDED.rescreen_interval_months,
         trading_effect = EXCLUDED.trading_effect,
         updated_at = now(),
         updated_by = _actor_id;

  INSERT INTO public.audit_log (actor_id, company_id, action, entity, entity_id, metadata)
  VALUES (_actor_id, NULL, 'institution.settings_update', 'institution', _institution_id::text,
          jsonb_build_object('before', _before, 'after', _after));

  RETURN _after;
END;
$function$;

REVOKE ALL ON FUNCTION public.admin_update_institution_settings(uuid, uuid, text, text, text, boolean, integer, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.admin_update_institution_settings(uuid, uuid, text, text, text, boolean, integer, text)
  TO service_role;

COMMENT ON FUNCTION public.admin_update_institution_settings(uuid, uuid, text, text, text, boolean, integer, text) IS
  'SECURITY-APPROVED: service_role only; actor must be platform_admin or institution admin; audited in audit_log (institution.settings_update) in the same transaction.';

DO $$
DECLARE
  fn text;
BEGIN
  FOREACH fn IN ARRAY ARRAY[
    'public._actor_can_admin_institution(uuid,uuid)',
    'public.admin_list_my_institutions(uuid)',
    'public.admin_get_institution(uuid,uuid)',
    'public.admin_update_institution(uuid,uuid,text,text)',
    'public.admin_update_institution_shariah_settings(uuid,uuid,text,boolean,integer,text)',
    'public.get_my_institution_shariah_policy(uuid)'
  ] LOOP
    EXECUTE format('ALTER FUNCTION %s OWNER TO postgres', fn);
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', fn);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', fn);
    EXECUTE format('COMMENT ON FUNCTION %s IS %L', fn,
      'SECURITY-APPROVED: service_role only; actor re-checked (platform_admin or institution admin where it writes/reads admin data); writes audited in audit_log in the same transaction.');
  END LOOP;
END $$;

-- ---------- self-check ----------
DO $$
DECLARE
  fn text;
BEGIN
  FOREACH fn IN ARRAY ARRAY[
    'public._actor_can_admin_institution(uuid,uuid)',
    'public.admin_list_my_institutions(uuid)',
    'public.admin_get_institution(uuid,uuid)',
    'public.admin_update_institution(uuid,uuid,text,text)',
    'public.admin_update_institution_shariah_settings(uuid,uuid,text,boolean,integer,text)',
    'public.admin_update_institution_settings(uuid,uuid,text,text,text,boolean,integer,text)',
    'public.get_my_institution_shariah_policy(uuid)'
  ] LOOP
    IF to_regprocedure(fn) IS NULL THEN
      RAISE EXCEPTION 'INSTITUTION_ADMIN_CHECK_FAILED: % missing', fn;
    END IF;
    IF has_function_privilege('anon', fn, 'EXECUTE') OR has_function_privilege('authenticated', fn, 'EXECUTE') THEN
      RAISE EXCEPTION 'INSTITUTION_ADMIN_CHECK_FAILED: API role can execute %', fn;
    END IF;
    IF NOT has_function_privilege('service_role', fn, 'EXECUTE') THEN
      RAISE EXCEPTION 'INSTITUTION_ADMIN_CHECK_FAILED: service_role cannot execute %', fn;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.oid = to_regprocedure(fn) AND p.prosecdef
                    AND p.proconfig @> ARRAY['search_path=public']::text[]) THEN
      RAISE EXCEPTION 'INSTITUTION_ADMIN_CHECK_FAILED: % not SECURITY DEFINER with pinned search_path', fn;
    END IF;
  END LOOP;
END $$;
