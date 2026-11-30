-- Phase 2 / S4: Shariah gate functions.
-- The ruling comes from public.current_shariah_status (unchanged). Settings come
-- from institution_shariah_settings via brands.company_id -> companies.institution_id.
-- A missing brand, company or settings row falls back to mode=mandatory with
-- required=true, which is the pre-Phase-2 behavior, so results are never NULL.
-- All functions are service_role only (callers are SECURITY DEFINER couplings).

CREATE OR REPLACE FUNCTION public._shariah_map(_status text)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path = public
AS $$
  SELECT CASE _status
           WHEN 'halal' THEN 'compliant'
           WHEN 'non_halal' THEN 'non_compliant'
           WHEN 'reviewing' THEN 'reviewing'
           ELSE 'required_missing'
         END;
$$;

-- Internal: resolve (required, trading_effect) for a brand (NULL brand -> defaults).
CREATE OR REPLACE FUNCTION public._shariah_brand_policy(_brand_id uuid, OUT required boolean, OUT trading_effect text)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT COALESCE(
           CASE COALESCE(s.mode, 'mandatory')
             WHEN 'disabled' THEN false
             WHEN 'mandatory' THEN true
             ELSE COALESCE(b.shariah_required, true)
           END, true),
         COALESCE(s.trading_effect, 'block_buys')
    FROM (SELECT 1) one
    LEFT JOIN public.brands b ON b.id = _brand_id
    LEFT JOIN public.companies c ON c.id = b.company_id
    LEFT JOIN public.institution_shariah_settings s
      ON s.institution_id = COALESCE(c.institution_id, '00000000-0000-0000-0000-000000000001'::uuid);
$$;

CREATE OR REPLACE FUNCTION public.shariah_gate(_brand_id uuid)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT CASE
           WHEN NOT p.required THEN 'not_applicable'
           ELSE public._shariah_map(public.current_shariah_status(b.symbol))
         END
    FROM public._shariah_brand_policy(_brand_id) p
    LEFT JOIN public.brands b ON b.id = _brand_id;
$$;

CREATE OR REPLACE FUNCTION public.shariah_gate_symbol(_symbol text)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT CASE
           WHEN NOT p.required THEN 'not_applicable'
           ELSE public._shariah_map(public.current_shariah_status(_symbol))
         END
    FROM public._shariah_brand_policy(
           (SELECT b.id FROM public.brands b WHERE b.symbol = upper(btrim(_symbol)) LIMIT 1)) p;
$$;

CREATE OR REPLACE FUNCTION public.shariah_buy_blocked(_brand_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT p.trading_effect = 'block_buys'
         AND public.shariah_gate(_brand_id) = 'non_compliant'
    FROM public._shariah_brand_policy(_brand_id) p;
$$;

CREATE OR REPLACE FUNCTION public.shariah_buy_blocked_symbol(_symbol text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT p.trading_effect = 'block_buys'
         AND public.shariah_gate_symbol(_symbol) = 'non_compliant'
    FROM public._shariah_brand_policy(
           (SELECT b.id FROM public.brands b WHERE b.symbol = upper(btrim(_symbol)) LIMIT 1)) p;
$$;

REVOKE ALL ON FUNCTION public._shariah_map(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public._shariah_brand_policy(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.shariah_gate(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.shariah_gate_symbol(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.shariah_buy_blocked(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.shariah_buy_blocked_symbol(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public._shariah_map(text) TO service_role;
GRANT EXECUTE ON FUNCTION public._shariah_brand_policy(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.shariah_gate(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.shariah_gate_symbol(text) TO service_role;
GRANT EXECUTE ON FUNCTION public.shariah_buy_blocked(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.shariah_buy_blocked_symbol(text) TO service_role;

COMMENT ON FUNCTION public.shariah_gate(uuid) IS
  'Phase 2: not_applicable|required_missing|compliant|non_compliant|reviewing from institution settings + current ruling. Never NULL.';
COMMENT ON FUNCTION public.shariah_gate_symbol(text) IS
  'Phase 2: shariah_gate by symbol; unknown symbol falls back to mandatory/required. Never NULL.';

DO $$
DECLARE
  f text;
BEGIN
  FOREACH f IN ARRAY ARRAY[
    'public._shariah_map(text)', 'public._shariah_brand_policy(uuid)',
    'public.shariah_gate(uuid)', 'public.shariah_gate_symbol(text)',
    'public.shariah_buy_blocked(uuid)', 'public.shariah_buy_blocked_symbol(text)']
  LOOP
    IF has_function_privilege('anon', f, 'EXECUTE')
       OR has_function_privilege('authenticated', f, 'EXECUTE') THEN
      RAISE EXCEPTION 'SHARIAH_GATE_CHECK_FAILED: API role can execute %', f;
    END IF;
  END LOOP;
  IF public.shariah_gate_symbol('__NO_SUCH_SYMBOL__') IS DISTINCT FROM 'required_missing'
     OR public.shariah_gate(NULL) IS NULL
     OR public.shariah_buy_blocked_symbol('__NO_SUCH_SYMBOL__') IS NULL THEN
    RAISE EXCEPTION 'SHARIAH_GATE_CHECK_FAILED: fallback returned unexpected/NULL result';
  END IF;
END $$;
