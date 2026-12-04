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
    INTO _r
    FROM (SELECT _inst AS id) x
    LEFT JOIN public.institution_shariah_settings s ON s.institution_id = x.id;
  RETURN _r;
END;
$function$;

DO $$
BEGIN
  IF (SELECT prosrc FROM pg_proc WHERE oid = to_regprocedure('public.get_my_institution_shariah_policy(uuid)')) LIKE '%closer%' THEN
    RAISE EXCEPTION 'INSTITUTION_POLICY_RESTORE_FAILED';
  END IF;
END $$;
