-- Phase 2 (S5): route the Shariah couplings through the institution gate.
-- Each body below is copied verbatim from its latest definition; only the
-- Shariah predicate changes. With mode=mandatory and shariah_required=true
-- (the backfilled default) behavior is identical to before.
--   set_instrument_published  <- 20261008030000
--   approve_listing           <- 20260926101000 (same signature and defaults)
--   match_order               <- 20260926101600 (the only order buy-block)
--   shariah_decisions_enforce <- 20260924100200 (trigger not recreated)
-- Intentionally unchanged: current_shariah_status, review_submission,
-- integrity_report, public_market_data.

CREATE OR REPLACE FUNCTION public.set_instrument_published(_symbol text, _published boolean, _actor_id uuid)
 RETURNS TABLE(brand_id uuid, company_id uuid, symbol text, published boolean, changed boolean, cancelled_orders integer)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
  _sym text := upper(btrim(COALESCE(_symbol, '')));
  _brand public.brands;
  _n integer := 0;
  _changed boolean;
BEGIN
  IF _actor_id IS NULL OR NOT public.has_role(_actor_id, 'platform_admin') THEN
    RAISE EXCEPTION 'FORBIDDEN_ADMIN_REQUIRED';
  END IF;
  IF _published IS NULL THEN RAISE EXCEPTION 'INVALID_INPUT'; END IF;
  IF _sym !~ '^[A-Z0-9._-]{1,32}$' THEN RAISE EXCEPTION 'INSTRUMENT_NOT_FOUND'; END IF;

  -- Symbol lock first (as every order path), then the rows.
  PERFORM pg_advisory_xact_lock(hashtext('match:' || _sym));

  SELECT * INTO _brand FROM public.brands b WHERE b.symbol = _sym FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'INSTRUMENT_NOT_FOUND'; END IF;

  IF _published THEN
    -- The reference price anchors the band; 0 means no admin has set one.
    IF NOT (_brand.reference_price > 0 AND _brand.reference_price <= 1000000000) THEN
      RAISE EXCEPTION 'INVALID_PRICE';
    END IF;
    -- Every listed instrument carries a ruling in force.
    IF public.shariah_gate(_brand.id) = 'required_missing' THEN
      RAISE EXCEPTION 'SHARIAH_RULING_REQUIRED';
    END IF;
    -- Only approved asset classes are listed (approve_listing lists through
    -- this function too).
    IF _brand.asset_class IS NULL OR _brand.asset_class NOT IN ('stock', 'fund', 'sukuk', 'brand') THEN
      RAISE EXCEPTION 'ASSET_CLASS_NOT_SUPPORTED';
    END IF;
  END IF;

  _changed := _brand.published IS DISTINCT FROM _published;
  IF _changed THEN
    PERFORM set_config('app.listing_control', 'on', true);
    UPDATE public.brands b SET published = _published WHERE b.id = _brand.id;
    PERFORM set_config('app.listing_control', 'off', true);
  END IF;

  IF NOT _published THEN
    _n := public.close_instrument_orders(_brand.symbol, 'delisted', _actor_id);
  END IF;

  -- Lifecycle: listing a Shariah-approved submission's instrument lists it.
  IF _published AND _brand.source_submission_id IS NOT NULL THEN
    PERFORM set_config('app.submission_control', 'on', true);
    UPDATE public.product_submissions s
       SET status = 'listed', listing_decided_by = _actor_id, listing_decided_at = now()
     WHERE s.id = _brand.source_submission_id
       AND s.company_id IS NOT DISTINCT FROM _brand.company_id
       AND s.status = 'approved';
    PERFORM set_config('app.submission_control', 'off', true);
  END IF;

  INSERT INTO public.audit_log (actor_id, company_id, action, entity, entity_id, metadata)
  VALUES (
    _actor_id, _brand.company_id,
    CASE WHEN _published THEN 'brand.publish' ELSE 'brand.unpublish' END,
    'brands', _brand.id::text,
    jsonb_build_object('symbol', _brand.symbol, 'changed', _changed, 'cancelledOrders', _n)
  );

  RETURN QUERY SELECT _brand.id, _brand.company_id, _brand.symbol, _published, _changed, _n;
END;
$function$;

REVOKE ALL ON FUNCTION public.set_instrument_published(text, boolean, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.set_instrument_published(text, boolean, uuid) TO service_role;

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

CREATE OR REPLACE FUNCTION public.match_order(
  _user_id uuid, _symbol text, _asset_class text, _side text, _type text,
  _qty numeric, _limit_price numeric DEFAULT NULL
) RETURNS TABLE(order_id uuid, filled_qty numeric, avg_price numeric, status text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
#variable_conflict use_column
DECLARE
  c_max_qty constant numeric := 10000000;
  c_max_notional constant numeric := 5000000;
  c_band constant numeric := 0.2;
  _brand public.brands;
  _opposite text;
  _price numeric;
  _ref numeric;
  _low numeric;
  _high numeric;
  _low_tick numeric;
  _high_tick numeric;
  _order_notional numeric;
  _cash numeric;
  _held numeric;
  _open numeric;
  _parties uuid[];
  my_order public.orders;
  cand public.orders;
  remaining numeric;
  trade_qty numeric;
  trade_price numeric;
  notional numeric;
  total_qty numeric := 0;
  total_cost numeric := 0;
  buyer uuid;
  seller uuid;
  buyer_cash numeric;
  seller_qty numeric;
  final_status text;
BEGIN
  -- Input validation (K1).
  IF _side IS NULL OR _side NOT IN ('buy', 'sell') THEN RAISE EXCEPTION 'INVALID_SIDE'; END IF;
  IF _type IS NULL OR _type NOT IN ('limit', 'market') THEN RAISE EXCEPTION 'INVALID_TYPE'; END IF;
  IF _qty IS NULL OR _qty = 'NaN'::numeric OR _qty <= 0 OR _qty > c_max_qty OR _qty <> trunc(_qty) THEN
    RAISE EXCEPTION 'INVALID_QTY';
  END IF;
  IF _type = 'limit' THEN
    IF _limit_price IS NULL OR _limit_price = 'NaN'::numeric OR _limit_price <= 0
       OR _limit_price > 1000000000 OR _limit_price <> round(_limit_price, 2) THEN
      RAISE EXCEPTION 'INVALID_PRICE';
    END IF;
    _price := _limit_price;
  ELSE
    _price := NULL;
  END IF;
  IF _user_id IS NULL THEN RAISE EXCEPTION 'FORBIDDEN_TRADER_REQUIRED'; END IF;

  -- One order path per trader at a time (placement, modify, restore,
  -- deactivation, withdrawals), taken before the symbol lock everywhere:
  -- the buying-power and holdings checks below then see the trader's other
  -- orders and cash movements.
  PERFORM pg_advisory_xact_lock(4242, hashtext(_user_id::text));

  IF NOT public.has_role(_user_id, 'trader') THEN
    RAISE EXCEPTION 'FORBIDDEN_TRADER_REQUIRED';
  END IF;

  SELECT * INTO _brand FROM public.brands b WHERE b.symbol = _symbol AND b.published;
  IF NOT FOUND THEN RAISE EXCEPTION 'INSTRUMENT_NOT_FOUND'; END IF;

  -- One matcher per symbol at a time (shared with cancel/replace/restore and
  -- the Shariah trigger).
  PERFORM pg_advisory_xact_lock(hashtext('match:' || _brand.symbol));

  IF public.shariah_buy_blocked(_brand.id) AND _side = 'buy' THEN
    RAISE EXCEPTION 'SHARIAH_BLOCKED';
  END IF;

  -- Reference price (previous close, else the listing reference) and the
  -- protection band. Trades of the current day do not move it.
  _ref := public.band_reference_price(_brand.symbol);
  IF _ref IS NULL OR _ref <= 0 THEN RAISE EXCEPTION 'PRICE_OUT_OF_BAND'; END IF;
  -- Band edges on the 0.01 tick (band_tick_edges): ±20% of the anchor,
  -- and never less than one tick either side of it (fixer, phase 3: a
  -- previous close of 0.04 no longer freezes the band at [0.04, 0.04]).
  SELECT e.low_tick, e.high_tick INTO _low_tick, _high_tick FROM public.band_tick_edges(_ref) e;
  IF _low_tick IS NULL OR _high_tick IS NULL OR _high_tick <= 0 OR _high_tick < _low_tick THEN
    RAISE EXCEPTION 'PRICE_OUT_OF_BAND';
  END IF;
  -- Limit prices are on the tick, so this is the band on the tick.
  IF _type = 'limit' AND (_price < _low_tick OR _price > _high_tick) THEN
    RAISE EXCEPTION 'PRICE_OUT_OF_BAND';
  END IF;

  -- Size limit and cash reserve: a market order is measured at the top of
  -- the band on the tick (phase 3), the worst price a market buy can fill
  -- at; a limit order at its limit.
  _order_notional := _qty * COALESCE(_price, _high_tick);
  IF _order_notional > c_max_notional THEN RAISE EXCEPTION 'ORDER_TOO_LARGE'; END IF;

  _opposite := CASE WHEN _side = 'buy' THEN 'sell' ELSE 'buy' END;

  -- Self-trade prevention: an order that would cross the trader's own
  -- resting order is refused (it would otherwise rest on a crossed book).
  IF EXISTS (
    SELECT 1 FROM public.orders o
     WHERE o.user_id = _user_id AND o.symbol = _brand.symbol AND o.side = _opposite
       AND o.status IN ('open', 'partial') AND o.price IS NOT NULL AND o.qty > o.filled_qty
       AND ((_side = 'buy' AND o.price <= COALESCE(_price, _high_tick))
         OR (_side = 'sell' AND o.price >= COALESCE(_price, _low_tick)))
  ) THEN
    RAISE EXCEPTION 'SELF_TRADE';
  END IF;

  -- The trader's own side must be covered, including what their other
  -- resting orders already promise (no spoofed depth).
  INSERT INTO public.portfolios (user_id, cash_balance) VALUES (_user_id, 0)
  ON CONFLICT (user_id) DO NOTHING;

  IF _side = 'buy' THEN
    SELECT p.cash_balance INTO _cash FROM public.portfolios p WHERE p.user_id = _user_id;
    _open := public.open_buy_reserve(_user_id);
    IF COALESCE(_cash, 0) < _order_notional + _open THEN RAISE EXCEPTION 'INSUFFICIENT_CASH'; END IF;
  ELSE
    SELECT ps.qty INTO _held FROM public.positions ps
     WHERE ps.user_id = _user_id AND ps.symbol = _brand.symbol;
    SELECT COALESCE(sum(o.qty - o.filled_qty), 0) INTO _open
      FROM public.orders o
     WHERE o.user_id = _user_id AND o.symbol = _brand.symbol AND o.side = 'sell'
       AND o.status IN ('open', 'partial');
    IF COALESCE(_held, 0) < _qty + _open THEN RAISE EXCEPTION 'INSUFFICIENT_QTY'; END IF;
  END IF;

  -- Defensive: resting buys on a non_halal symbol must never fill.
  IF public.shariah_buy_blocked(_brand.id) THEN
    PERFORM public.cancel_shariah_blocked_buys(_brand.symbol, NULL);
  END IF;

  -- created_at is taken after the locks, so time priority follows the real
  -- arrival order.
  INSERT INTO public.orders
    (user_id, symbol, asset_class, side, type, qty, price, status, filled_qty, filled_notional, created_at, updated_at)
  VALUES
    (_user_id, _brand.symbol, _brand.asset_class, _side, _type, _qty, _price, 'open', 0, 0,
     clock_timestamp(), clock_timestamp())
  RETURNING * INTO my_order;

  -- Lock every portfolio this order may touch, in user_id order, before any
  -- cash moves: two matchers on different symbols with overlapping traders
  -- then always lock in the same order and cannot deadlock.
  SELECT array_agg(DISTINCT o.user_id) INTO _parties
    FROM public.orders o
   WHERE o.symbol = _brand.symbol AND o.side = _opposite
     AND o.status IN ('open', 'partial') AND o.user_id <> _user_id
     AND o.price IS NOT NULL AND o.qty > o.filled_qty
     AND ((_side = 'buy' AND o.price <= COALESCE(_price, _high_tick))
       OR (_side = 'sell' AND o.price >= COALESCE(_price, _low_tick)));
  _parties := array_append(COALESCE(_parties, ARRAY[]::uuid[]), _user_id);
  INSERT INTO public.portfolios (user_id, cash_balance)
  SELECT u, 0 FROM unnest(_parties) AS u
  ON CONFLICT (user_id) DO NOTHING;
  PERFORM 1 FROM public.portfolios p
   WHERE p.user_id = ANY(_parties)
   ORDER BY p.user_id
     FOR UPDATE;

  remaining := _qty;
  FOR cand IN
    SELECT * FROM public.orders o
     WHERE o.symbol = _brand.symbol AND o.side = _opposite
       AND o.status IN ('open', 'partial') AND o.user_id <> _user_id
       AND o.price IS NOT NULL AND o.qty > o.filled_qty
       AND ((_side = 'buy' AND o.price <= COALESCE(_price, _high_tick))
         OR (_side = 'sell' AND o.price >= COALESCE(_price, _low_tick)))
     ORDER BY CASE WHEN _side = 'buy' THEN o.price ELSE -o.price END ASC,
              o.created_at ASC, o.id ASC
     FOR UPDATE
  LOOP
    EXIT WHEN remaining <= 0;

    -- Legacy rows that break K1 (fractional remaining units, off-tick price)
    -- are taken off the book, never filled.
    IF (cand.qty - cand.filled_qty) <> trunc(cand.qty - cand.filled_qty)
       OR cand.price <> round(cand.price, 2) THEN
      PERFORM public.engine_cancel_order(cand.id, 'engine_cancel_invalid_order', NULL);
      CONTINUE;
    END IF;

    -- An investor whose trading access was withdrawn cannot trade, not even
    -- as the passive side.
    IF NOT public.has_role(cand.user_id, 'trader') THEN
      PERFORM public.engine_cancel_order(cand.id, 'engine_cancel_inactive_trader', NULL);
      CONTINUE;
    END IF;

    trade_qty := LEAST(remaining, cand.qty - cand.filled_qty);
    CONTINUE WHEN trade_qty <= 0;
    -- Resting price, kept inside the band. A resting ask below the band
    -- trades at the band floor, a resting bid above it at the band ceiling:
    -- never worse than the resting order's limit, never outside the band.
    -- Both are on the 0.01 tick; scale 2 keeps trades.price and the ledger
    -- notes readable ('@ 360.00', not the division's 16 decimals).
    trade_price := round(CASE WHEN _side = 'buy' THEN GREATEST(cand.price, _low_tick)
                              ELSE LEAST(cand.price, _high_tick) END, 2);
    -- One rounded amount, debited and credited identically.
    notional := round(trade_qty * trade_price, 2);

    IF _side = 'buy' THEN
      buyer := _user_id; seller := cand.user_id;
    ELSE
      buyer := cand.user_id; seller := _user_id;
    END IF;

    SELECT p.cash_balance INTO buyer_cash FROM public.portfolios p WHERE p.user_id = buyer FOR UPDATE;
    IF COALESCE(buyer_cash, 0) < notional THEN
      IF buyer = cand.user_id THEN
        PERFORM public.engine_cancel_order(cand.id, 'engine_cancel_insufficient_cash', NULL);
        CONTINUE;
      END IF;
      RAISE EXCEPTION 'INSUFFICIENT_CASH';
    END IF;

    SELECT ps.qty INTO seller_qty FROM public.positions ps
     WHERE ps.user_id = seller AND ps.symbol = _brand.symbol FOR UPDATE;
    IF COALESCE(seller_qty, 0) < trade_qty THEN
      IF seller = cand.user_id THEN
        PERFORM public.engine_cancel_order(cand.id, 'engine_cancel_insufficient_qty', NULL);
        CONTINUE;
      END IF;
      RAISE EXCEPTION 'INSUFFICIENT_QTY';
    END IF;

    INSERT INTO public.trades
      (symbol, asset_class, qty, price, buy_order_id, sell_order_id, buyer_id, seller_id, created_at)
    VALUES
      (_brand.symbol, _brand.asset_class, trade_qty, trade_price,
       CASE WHEN _side = 'buy' THEN my_order.id ELSE cand.id END,
       CASE WHEN _side = 'buy' THEN cand.id ELSE my_order.id END,
       buyer, seller, clock_timestamp());

    PERFORM public.apply_trade_position(buyer, _brand.symbol, _brand.asset_class, 'buy', trade_qty, trade_price);
    PERFORM public.apply_trade_position(seller, _brand.symbol, _brand.asset_class, 'sell', trade_qty, trade_price);

    PERFORM public.post_cash_movement(buyer, 'order_buy', -notional,
      CASE WHEN _side = 'buy' THEN my_order.id ELSE cand.id END,
      'buy ' || trade_qty || ' ' || _brand.symbol || ' @ ' || trade_price, buyer);
    PERFORM public.post_cash_movement(seller, 'order_sell', notional,
      CASE WHEN _side = 'buy' THEN cand.id ELSE my_order.id END,
      'sell ' || trade_qty || ' ' || _brand.symbol || ' @ ' || trade_price, seller);

    -- phase 3: filled_price is the resting order's exact average fill
    -- price, from the sum of its fill amounts (no running re-rounding).
    UPDATE public.orders o
       SET filled_qty = cand.filled_qty + trade_qty,
           filled_notional = cand.filled_notional + notional,
           filled_price = round((cand.filled_notional + notional) / (cand.filled_qty + trade_qty), 4),
           status = CASE WHEN cand.filled_qty + trade_qty >= cand.qty THEN 'filled' ELSE 'partial' END,
           filled_at = clock_timestamp(),
           updated_at = clock_timestamp()
     WHERE o.id = cand.id;

    remaining := remaining - trade_qty;
    total_qty := total_qty + trade_qty;
    total_cost := total_cost + notional;
  END LOOP;

  IF remaining <= 0 THEN
    final_status := 'filled';
  ELSIF _type = 'market' THEN
    -- K3: a market order never rests; the unfilled remainder is cancelled.
    final_status := 'cancelled';
  ELSIF total_qty > 0 THEN
    final_status := 'partial';
  ELSE
    final_status := 'open';
  END IF;

  UPDATE public.orders o
     SET filled_qty = total_qty,
         filled_notional = total_cost,
         status = final_status,
         filled_price = CASE WHEN total_qty > 0 THEN round(total_cost / total_qty, 4) ELSE NULL END,
         filled_at = CASE WHEN total_qty > 0 THEN clock_timestamp() ELSE NULL END,
         updated_at = clock_timestamp()
   WHERE o.id = my_order.id;

  IF final_status = 'cancelled' THEN
    INSERT INTO public.orders_audit
      (order_id, action, previous_qty, previous_price, new_qty, new_price, changed_by, previous_status, new_status)
    VALUES (my_order.id, 'market_unfilled', _qty, NULL, total_qty, NULL, NULL, 'open', 'cancelled');
  END IF;

  RETURN QUERY SELECT my_order.id, total_qty,
    CASE WHEN total_qty > 0 THEN round(total_cost / total_qty, 4) ELSE NULL::numeric END,
    final_status;
END;
$$;
REVOKE ALL ON FUNCTION public.match_order(uuid, text, text, text, text, numeric, numeric) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.match_order(uuid, text, text, text, text, numeric, numeric) TO service_role;

CREATE OR REPLACE FUNCTION public.shariah_decisions_enforce()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  s text;
  syms text[] := ARRAY[NEW.symbol];
BEGIN
  IF TG_OP = 'UPDATE' AND OLD.symbol IS DISTINCT FROM NEW.symbol THEN
    syms := syms || OLD.symbol;
  END IF;
  FOREACH s IN ARRAY syms LOOP
    PERFORM pg_advisory_xact_lock(hashtext('match:' || s));
    IF public.shariah_buy_blocked_symbol(s) THEN
      PERFORM public.cancel_shariah_blocked_buys(s, COALESCE(auth.uid(), NEW.updated_by, NEW.reviewer_id));
    END IF;
  END LOOP;
  RETURN NULL;
END;
$$;
REVOKE ALL ON FUNCTION public.shariah_decisions_enforce() FROM PUBLIC, anon, authenticated;

-- Self-check.
DO $$
DECLARE
  fn text;
  n integer;
BEGIN
  FOREACH fn IN ARRAY ARRAY[
    'public.set_instrument_published(text, boolean, uuid)',
    'public.approve_listing(uuid, uuid, numeric, uuid, numeric, numeric, text)',
    'public.match_order(uuid, text, text, text, text, numeric, numeric)',
    'public.shariah_decisions_enforce()'
  ] LOOP
    IF to_regprocedure(fn) IS NULL THEN RAISE EXCEPTION 'S5: % missing', fn; END IF;
    IF (SELECT prosrc FROM pg_proc WHERE oid = to_regprocedure(fn)) !~ 'shariah_(gate|buy_blocked)' THEN
      RAISE EXCEPTION 'S5: % does not call the Shariah gate', fn;
    END IF;
    IF (SELECT prosrc FROM pg_proc WHERE oid = to_regprocedure(fn)) ~ 'current_shariah_status' THEN
      RAISE EXCEPTION 'S5: % still reads current_shariah_status directly', fn;
    END IF;
    IF has_function_privilege('anon', fn, 'EXECUTE')
       OR has_function_privilege('authenticated', fn, 'EXECUTE') THEN
      RAISE EXCEPTION 'S5: anon/authenticated can execute %', fn;
    END IF;
  END LOOP;
  SELECT count(*) INTO n FROM pg_proc p JOIN pg_namespace ns ON ns.oid = p.pronamespace
   WHERE ns.nspname = 'public' AND p.proname = 'approve_listing';
  IF n <> 1 THEN RAISE EXCEPTION 'S5: expected 1 approve_listing overload, found %', n; END IF;
END;
$$;
