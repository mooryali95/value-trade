-- Phase 2 / slice 2 / S1: move the remaining behavior-deciding readers of
-- public.current_shariah_status onto the Shariah gate, and expose the gate to
-- signed-in readers through ONE new function, public_shariah_gates().
--
-- * integrity_report (latest body: 20260926101200): published_ready now asks
--   the gate. The old rule flagged a published brand only when NO ruling was in
--   force (current_shariah_status IS NULL). The gate maps exactly that case to
--   'required_missing' when Shariah screening is required, and returns
--   'not_applicable' when the institution does not require it. So under
--   mandatory the check is identical; an unscreened instrument of a
--   disabled/optional (not required) institution is no longer a violation.
-- * review_submission (latest body: 20260926101800): the decision "reuse the
--   ruling in force instead of recording a new halal ruling" now asks the gate
--   (compliant or not_applicable). Under mandatory compliant <=> halal, so it is
--   identical. The previous ruling (_current) is still read for the conflict
--   check and the audit row: that is ruling data, not readiness.
-- * public_* functions: NO signature or return-type change (20261015090000
--   lists them; security.sh keys allowlists on them). shariah_status keeps the
--   raw ruling. The gate is exposed by public_shariah_gates() instead.
-- Idempotent.

-- ---------------------------------------------------------------------------
-- integrity_report: copied from 20260926101200, published_ready changed only.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.integrity_report()
RETURNS TABLE (check_key text, ok boolean, violations bigint, sample jsonb)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
SET statement_timeout = '20s'
SET jit = off
AS $$
DECLARE
  _n bigint;
  _s jsonb;
BEGIN
  -- cash_matches_ledger
  WITH l AS (SELECT user_id, sum(amount) AS total FROM public.cash_ledger GROUP BY user_id),
  bad AS (
    SELECT COALESCE(p.user_id, l.user_id) AS user_id
      FROM public.portfolios p FULL JOIN l ON l.user_id = p.user_id
     WHERE COALESCE(p.cash_balance, 0) <> COALESCE(l.total, 0)
  )
  SELECT count(*), COALESCE((SELECT jsonb_agg(user_id) FROM (SELECT user_id FROM bad ORDER BY user_id LIMIT 5) x), '[]'::jsonb)
    INTO _n, _s FROM bad;
  RETURN QUERY SELECT 'cash_matches_ledger'::text, _n = 0, _n, _s;

  -- trade_cash_balanced
  SELECT COALESCE(sum(amount), 0) INTO _s FROM public.cash_ledger WHERE kind IN ('order_buy', 'order_sell');
  _n := CASE WHEN (_s #>> '{}')::numeric = 0 THEN 0 ELSE 1 END;
  RETURN QUERY SELECT 'trade_cash_balanced'::text, _n = 0, _n,
    CASE WHEN _n = 0 THEN '[]'::jsonb ELSE jsonb_build_array(_s) END;

  -- no_negative_cash
  SELECT count(*), COALESCE((SELECT jsonb_agg(user_id) FROM (SELECT user_id FROM public.portfolios WHERE cash_balance < 0 ORDER BY user_id LIMIT 5) x), '[]'::jsonb)
    INTO _n, _s FROM public.portfolios WHERE cash_balance < 0;
  RETURN QUERY SELECT 'no_negative_cash'::text, _n = 0, _n, _s;

  -- units_match_history
  WITH moves AS (
    SELECT user_id, upper(symbol) AS symbol, qty FROM public.unit_issuances
    UNION ALL SELECT buyer_id, upper(symbol), qty FROM public.trades
    UNION ALL SELECT seller_id, upper(symbol), -qty FROM public.trades
  ), expected AS (SELECT user_id, symbol, sum(qty) AS qty FROM moves GROUP BY 1, 2),
  held AS (SELECT user_id, upper(symbol) AS symbol, sum(qty) AS qty FROM public.positions GROUP BY 1, 2),
  bad AS (
    SELECT COALESCE(h.user_id, e.user_id) AS user_id, COALESCE(h.symbol, e.symbol) AS symbol
      FROM held h FULL JOIN expected e ON e.user_id = h.user_id AND e.symbol = h.symbol
     WHERE COALESCE(h.qty, 0) <> COALESCE(e.qty, 0)
  )
  SELECT count(*), COALESCE((SELECT jsonb_agg(jsonb_build_object('user', user_id, 'symbol', symbol))
                               FROM (SELECT * FROM bad ORDER BY symbol, user_id LIMIT 5) x), '[]'::jsonb)
    INTO _n, _s FROM bad;
  RETURN QUERY SELECT 'units_match_history'::text, _n = 0, _n, _s;

  -- units_conserved_per_symbol
  WITH issued AS (SELECT upper(symbol) AS symbol, sum(qty) AS qty FROM public.unit_issuances GROUP BY 1),
  held AS (SELECT upper(symbol) AS symbol, sum(qty) AS qty FROM public.positions GROUP BY 1),
  bad AS (
    SELECT COALESCE(h.symbol, i.symbol) AS symbol
      FROM held h FULL JOIN issued i ON i.symbol = h.symbol
     WHERE COALESCE(h.qty, 0) <> COALESCE(i.qty, 0)
  )
  SELECT count(*), COALESCE((SELECT jsonb_agg(symbol) FROM (SELECT symbol FROM bad ORDER BY symbol LIMIT 5) x), '[]'::jsonb)
    INTO _n, _s FROM bad;
  RETURN QUERY SELECT 'units_conserved_per_symbol'::text, _n = 0, _n, _s;

  -- no_negative_positions
  SELECT count(*), COALESCE((SELECT jsonb_agg(jsonb_build_object('user', user_id, 'symbol', symbol))
                               FROM (SELECT user_id, symbol FROM public.positions WHERE qty < 0 ORDER BY symbol, user_id LIMIT 5) x), '[]'::jsonb)
    INTO _n, _s FROM public.positions WHERE qty < 0;
  RETURN QUERY SELECT 'no_negative_positions'::text, _n = 0, _n, _s;

  -- orders_fill_within_qty
  SELECT count(*), COALESCE((SELECT jsonb_agg(id) FROM (SELECT id FROM public.orders WHERE filled_qty < 0 OR filled_qty > qty ORDER BY id LIMIT 5) x), '[]'::jsonb)
    INTO _n, _s FROM public.orders WHERE filled_qty < 0 OR filled_qty > qty;
  RETURN QUERY SELECT 'orders_fill_within_qty'::text, _n = 0, _n, _s;

  -- no_resting_on_unpublished
  WITH bad AS (
    SELECT o.id FROM public.orders o
     WHERE o.status IN ('open', 'partial')
       AND NOT EXISTS (SELECT 1 FROM public.brands b WHERE b.symbol = upper(btrim(o.symbol)) AND b.published)
  )
  SELECT count(*), COALESCE((SELECT jsonb_agg(id) FROM (SELECT id FROM bad ORDER BY id LIMIT 5) x), '[]'::jsonb)
    INTO _n, _s FROM bad;
  RETURN QUERY SELECT 'no_resting_on_unpublished'::text, _n = 0, _n, _s;

  -- trades_reference_orders
  WITH bad AS (
    SELECT t.id FROM public.trades t
      LEFT JOIN public.orders bo ON bo.id = t.buy_order_id
      LEFT JOIN public.orders so ON so.id = t.sell_order_id
     WHERE bo.id IS NULL OR so.id IS NULL
        OR bo.user_id <> t.buyer_id OR so.user_id <> t.seller_id
        OR bo.side <> 'buy' OR so.side <> 'sell'
        OR upper(bo.symbol) <> upper(t.symbol) OR upper(so.symbol) <> upper(t.symbol)
  )
  SELECT count(*), COALESCE((SELECT jsonb_agg(id) FROM (SELECT id FROM bad ORDER BY id LIMIT 5) x), '[]'::jsonb)
    INTO _n, _s FROM bad;
  RETURN QUERY SELECT 'trades_reference_orders'::text, _n = 0, _n, _s;

  -- published_ready (gate: a required screening with no ruling in force)
  WITH bad AS (
    SELECT b.symbol FROM public.brands b
     WHERE b.published
       AND (NOT (b.reference_price > 0) OR public.shariah_gate(b.id) = 'required_missing')
  )
  SELECT count(*), COALESCE((SELECT jsonb_agg(symbol) FROM (SELECT symbol FROM bad ORDER BY symbol LIMIT 5) x), '[]'::jsonb)
    INTO _n, _s FROM bad;
  RETURN QUERY SELECT 'published_ready'::text, _n = 0, _n, _s;

  -- cost_basis_not_negative (only when the column exists)
  IF EXISTS (SELECT 1 FROM information_schema.columns
              WHERE table_schema = 'public' AND table_name = 'positions' AND column_name = 'cost_basis') THEN
    EXECUTE $q$
      SELECT count(*), COALESCE((SELECT jsonb_agg(jsonb_build_object('user', user_id, 'symbol', symbol))
                                   FROM (SELECT user_id, symbol FROM public.positions WHERE cost_basis < 0 ORDER BY symbol, user_id LIMIT 5) x), '[]'::jsonb)
        FROM public.positions WHERE cost_basis < 0
    $q$ INTO _n, _s;
    RETURN QUERY SELECT 'cost_basis_not_negative'::text, _n = 0, _n, _s;
  END IF;
END;
$$;

COMMENT ON FUNCTION public.integrity_report() IS
  'Read-only ledger / market invariant checks for /admin/health. Service role only.';
REVOKE ALL ON FUNCTION public.integrity_report() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.integrity_report() TO service_role;

-- ---------------------------------------------------------------------------
-- review_submission: copied from 20260926101800; only the reuse decision moved
-- onto the gate.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.review_submission(
  _submission_id uuid,
  _reviewer_id uuid,
  _decision text,
  _reason text DEFAULT NULL,
  _replace_ruling boolean DEFAULT false
)
RETURNS TABLE (
  submission_id uuid,
  status text,
  symbol text,
  brand_id uuid,
  ruling_id uuid,
  ruling_recorded boolean,
  previous_ruling text
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
#variable_conflict use_column
DECLARE
  _sub public.product_submissions;
  _sym text;
  _why text := NULLIF(btrim(COALESCE(_reason, '')), '');
  _brand public.brands;
  _brand_id uuid;
  _current text;
  _ruling uuid;
  _recorded boolean := false;
BEGIN
  IF _reviewer_id IS NULL OR NOT public.has_role(_reviewer_id, 'shariah_board') THEN
    RAISE EXCEPTION 'FORBIDDEN';
  END IF;
  IF _decision IS NULL OR _decision NOT IN ('approved', 'rejected') THEN
    RAISE EXCEPTION 'INVALID_INPUT';
  END IF;
  IF _why IS NOT NULL AND char_length(_why) > 600 THEN RAISE EXCEPTION 'INVALID_INPUT'; END IF;
  IF _decision = 'rejected' AND char_length(COALESCE(_why, '')) < 10 THEN
    RAISE EXCEPTION 'REJECTION_REASON_REQUIRED';
  END IF;

  SELECT * INTO _sub FROM public.product_submissions s WHERE s.id = _submission_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'SUBMISSION_NOT_FOUND'; END IF;
  IF _sub.status <> 'pending' THEN RAISE EXCEPTION 'SUBMISSION_NOT_PENDING'; END IF;

  _sym := upper(btrim(_sub.symbol));

  IF _decision = 'approved' THEN
    IF _sym !~ '^[A-Z0-9._-]{1,32}$' THEN RAISE EXCEPTION 'INVALID_SYMBOL'; END IF;
    -- The engine's per-symbol lock (the ruling trigger takes it too).
    PERFORM pg_advisory_xact_lock(hashtext('match:' || _sym));

    SELECT * INTO _brand FROM public.brands b WHERE b.symbol = _sym FOR UPDATE;
    IF FOUND THEN
      -- Another company's (or an unowned seeded) instrument.
      IF _brand.company_id IS DISTINCT FROM _sub.company_id THEN
        RAISE EXCEPTION 'SYMBOL_TAKEN';
      END IF;
      -- Never the listing state or the reference price.
      UPDATE public.brands b
         SET name_ar = _sub.name_ar, name_en = _sub.name_en, sector = _sub.sector,
             asset_class = _sub.asset_class, source_submission_id = _sub.id
       WHERE b.id = _brand.id;
      _brand_id := _brand.id;
    ELSE
      IF EXISTS (SELECT 1 FROM public.brands b WHERE b.slug = lower(_sym)) THEN
        RAISE EXCEPTION 'SYMBOL_TAKEN';
      END IF;
      INSERT INTO public.brands (symbol, slug, name_ar, name_en, sector, asset_class, company_id,
                                 source_submission_id, published, reference_price)
      VALUES (_sym, lower(_sym), _sub.name_ar, _sub.name_en, _sub.sector, _sub.asset_class,
              _sub.company_id, _sub.id, false, 0)
      RETURNING id INTO _brand_id;
    END IF;

    -- The ruling in force is never overridden silently.
    _current := public.current_shariah_status(_sym);
    IF public.shariah_gate(_brand_id) IN ('compliant', 'not_applicable') THEN
      SELECT d.id INTO _ruling FROM public.shariah_decisions d
       WHERE d.symbol = _sym
       ORDER BY d.effective_at DESC, d.created_at DESC, d.id DESC
       LIMIT 1;
    ELSE
      IF _current IS NOT NULL THEN
        IF NOT COALESCE(_replace_ruling, false) THEN
          RAISE EXCEPTION 'SHARIAH_RULING_CONFLICT'
            USING DETAIL = format('The ruling in force for %s is %s.', _sym, _current);
        END IF;
        IF char_length(COALESCE(_why, '')) < 10 THEN
          RAISE EXCEPTION 'RULING_CHANGE_REASON_REQUIRED';
        END IF;
      END IF;
      -- The reason is also the change reason when a ruling is replaced
      -- (trg_shariah_supersede_reason requires one; 20260926101800).
      INSERT INTO public.shariah_decisions (symbol, status, reason, reviewer_id, updated_by, change_reason)
      VALUES (_sym, 'halal', _why, _reviewer_id, _reviewer_id,
              CASE WHEN _current IS NOT NULL THEN _why END)
      RETURNING id INTO _ruling;
      _recorded := true;
    END IF;
  END IF;

  PERFORM set_config('app.submission_control', 'on', true);
  UPDATE public.product_submissions s
     SET status = _decision,
         reviewer_id = _reviewer_id,
         review_reason = _why,
         reviewed_at = now(),
         shariah_decision_id = _ruling
   WHERE s.id = _sub.id;
  PERFORM set_config('app.submission_control', 'off', true);

  INSERT INTO public.audit_log (actor_id, company_id, action, entity, entity_id, metadata)
  VALUES (
    _reviewer_id, _sub.company_id,
    CASE WHEN _decision = 'approved' THEN 'submission.approve' ELSE 'submission.reject' END,
    'product_submissions', _sub.id::text,
    jsonb_build_object('symbol', _sym, 'rulingRecorded', _recorded, 'rulingId', _ruling,
                       'previousRuling', _current, 'brandId', _brand_id)
  );

  RETURN QUERY SELECT _sub.id, _decision, _sym, _brand_id, _ruling, _recorded, _current;
END;
$$;
REVOKE ALL ON FUNCTION public.review_submission(uuid, uuid, text, text, boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.review_submission(uuid, uuid, text, text, boolean) TO service_role;

-- ---------------------------------------------------------------------------
-- public_shariah_gates: the gate of every published instrument, for signed-in
-- readers. No ids of people; brand_id/symbol/gate only.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.public_shariah_gates()
RETURNS TABLE (brand_id uuid, symbol text, shariah_gate text)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT b.id, b.symbol, public.shariah_gate(b.id)
    FROM public.brands b
   WHERE b.published
   ORDER BY b.symbol;
$$;
ALTER FUNCTION public.public_shariah_gates() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.public_shariah_gates() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.public_shariah_gates() TO authenticated, service_role;
COMMENT ON FUNCTION public.public_shariah_gates() IS
  'SECURITY-APPROVED authenticated: Shariah gate (not_applicable|required_missing|compliant|non_compliant|reviewing) of published instruments only; no personal data.';

-- ---------------------------------------------------------------------------
-- Self-check.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  fn text;
  n bigint;
BEGIN
  FOREACH fn IN ARRAY ARRAY[
    'public.integrity_report()',
    'public.review_submission(uuid, uuid, text, text, boolean)',
    'public.public_shariah_gates()'
  ] LOOP
    IF to_regprocedure(fn) IS NULL THEN RAISE EXCEPTION 'S1: % missing', fn; END IF;
    IF NOT (SELECT prosecdef FROM pg_proc WHERE oid = to_regprocedure(fn)) THEN
      RAISE EXCEPTION 'S1: % is not SECURITY DEFINER', fn;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_proc p, unnest(p.proconfig) c
                    WHERE p.oid = to_regprocedure(fn) AND c = 'search_path=public') THEN
      RAISE EXCEPTION 'S1: % has no pinned search_path', fn;
    END IF;
    IF (SELECT prosrc FROM pg_proc WHERE oid = to_regprocedure(fn)) !~ 'shariah_gate' THEN
      RAISE EXCEPTION 'S1: % does not call the Shariah gate', fn;
    END IF;
    IF has_function_privilege('anon', fn, 'EXECUTE') THEN
      RAISE EXCEPTION 'S1: anon can execute %', fn;
    END IF;
  END LOOP;
  IF (SELECT prosrc FROM pg_proc WHERE oid = to_regprocedure('public.integrity_report()')) ~ 'current_shariah_status' THEN
    RAISE EXCEPTION 'S1: integrity_report still reads current_shariah_status directly';
  END IF;
  IF has_function_privilege('authenticated', 'public.integrity_report()', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.review_submission(uuid, uuid, text, text, boolean)', 'EXECUTE') THEN
    RAISE EXCEPTION 'S1: authenticated can execute a service-role function';
  END IF;
  IF NOT has_function_privilege('authenticated', 'public.public_shariah_gates()', 'EXECUTE') THEN
    RAISE EXCEPTION 'S1: authenticated cannot execute public_shariah_gates';
  END IF;
  -- Gate grants are not widened.
  IF has_function_privilege('authenticated', 'public.shariah_gate(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'S1: shariah_gate became executable by authenticated';
  END IF;
  -- Parity under mandatory (required) brands: compliant <=> halal, and
  -- required_missing <=> no ruling in force (the old published_ready rule).
  SELECT count(*) INTO n
    FROM public.brands b
    CROSS JOIN LATERAL public._shariah_brand_policy(b.id) p
   WHERE p.required
     AND ((public.shariah_gate(b.id) = 'compliant') IS DISTINCT FROM (COALESCE(public.current_shariah_status(b.symbol), '') = 'halal')
       OR (public.shariah_gate(b.id) = 'required_missing') IS DISTINCT FROM (public.current_shariah_status(b.symbol) IS NULL));
  IF n <> 0 THEN RAISE EXCEPTION 'S1: gate readiness differs from the ruling for % required brand(s)', n; END IF;
END;
$$;
