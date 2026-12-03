-- ============================================================================
-- Phase 2 / slice 2 (S2): institution-scoped business reads.
--
-- Cross-user market reads are restricted to the caller's institution(s):
--   * brands_read_published_signed_in (the only cross-user brands policy) now
--     also requires the brand's institution to be visible to the caller;
--   * the public_* market RPCs (CREATE OR REPLACE, the EXACT signatures and
--     return types listed in 20261015090000; no DROP, so grants, owner and
--     SECURITY-APPROVED comments are kept) and public_shariah_gates()
--     (20261101090000) return only instruments of visible institutions.
-- Visible = caller is a member of the institution, OR has platform_admin
-- (global view), OR is not an API role (service_role / migration role: the
-- server keeps its global view). anon sees nothing (and has no EXECUTE).
-- A brand's institution is its company's; a brand without company belongs to
-- the default institution.
--
-- Behavior-identical with the single default institution: every existing
-- auth user is backfilled as a member of it (BEFORE the policy changes), and
-- trg_auth_user_default_institution adds every new user. Own-row policies
-- (orders, trades, positions, company members, submissions) are untouched.
-- get_order_book / get_symbol_last_trade are not changed in this file.
-- Idempotent. Grants nothing to anon.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- 1) Backfill: every user is a member of the default institution.
-- ---------------------------------------------------------------------------
INSERT INTO public.institution_members (institution_id, user_id, role)
SELECT public.default_institution_id(), u.id, 'member'::public.institution_role
  FROM auth.users u
ON CONFLICT (institution_id, user_id) DO NOTHING;

-- ---------------------------------------------------------------------------
-- 2) New users join the default institution (separate trigger; handle_new_user
--    is not touched).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.auth_user_default_institution()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
  INSERT INTO public.institution_members (institution_id, user_id, role)
  VALUES (public.default_institution_id(), NEW.id, 'member')
  ON CONFLICT (institution_id, user_id) DO NOTHING;
  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION public.auth_user_default_institution() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_auth_user_default_institution ON auth.users;
CREATE TRIGGER trg_auth_user_default_institution AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.auth_user_default_institution();

-- ---------------------------------------------------------------------------
-- 3) Helpers. The caller is always auth.uid() (no cross-tenant oracle).
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.my_institution_ids()
RETURNS SETOF uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
  SELECT m.institution_id FROM public.institution_members m WHERE m.user_id = auth.uid()
$$;

CREATE OR REPLACE FUNCTION public.can_see_institution(_institution_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
  SELECT CASE
    WHEN COALESCE(current_setting('role', true), 'none') = 'anon' THEN false
    WHEN COALESCE(current_setting('role', true), 'none') <> 'authenticated' THEN true
    WHEN auth.uid() IS NULL THEN false
    WHEN public.has_role(auth.uid(), 'platform_admin') THEN true
    ELSE EXISTS (SELECT 1 FROM public.institution_members m
                  WHERE m.institution_id = _institution_id AND m.user_id = auth.uid())
  END
$$;

CREATE OR REPLACE FUNCTION public.brand_institution_id(_brand_id uuid)
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
  SELECT COALESCE(c.institution_id, public.default_institution_id())
    FROM public.brands b
    LEFT JOIN public.companies c ON c.id = b.company_id
   WHERE b.id = _brand_id
$$;

CREATE OR REPLACE FUNCTION public.symbol_institution_id(_symbol text)
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
  SELECT COALESCE(c.institution_id, public.default_institution_id())
    FROM public.brands b
    LEFT JOIN public.companies c ON c.id = b.company_id
   WHERE b.symbol = upper(btrim(_symbol))
    LIMIT 1
$$;

REVOKE ALL ON FUNCTION public.my_institution_ids() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.can_see_institution(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.brand_institution_id(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.symbol_institution_id(text) FROM PUBLIC, anon, authenticated;
-- my_institution_ids / can_see_institution / brand_institution_id are RLS
-- helpers (the brands policy below evaluates them as authenticated).
GRANT EXECUTE ON FUNCTION public.my_institution_ids() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.can_see_institution(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.brand_institution_id(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.symbol_institution_id(text) TO service_role;

COMMENT ON FUNCTION public.my_institution_ids() IS
  'SECURITY-APPROVED authenticated: institution ids of auth.uid() only (RLS helper).';
COMMENT ON FUNCTION public.can_see_institution(uuid) IS
  'SECURITY-APPROVED authenticated: boolean, may auth.uid() see the institution (member or platform_admin; non-API roles always; anon never).';
COMMENT ON FUNCTION public.brand_institution_id(uuid) IS
  'SECURITY-APPROVED authenticated: institution id of a brand (company institution, else default). RLS helper; no personal data.';
COMMENT ON FUNCTION public.symbol_institution_id(text) IS
  'SECURITY-APPROVED service_role: institution id of a symbol.';

-- ---------------------------------------------------------------------------
-- 4) The cross-user brands policy, AND-constrained. Own-row and admin
--    policies are untouched.
-- ---------------------------------------------------------------------------
DROP POLICY IF EXISTS "brands_read_published_signed_in" ON public.brands;
CREATE POLICY "brands_read_published_signed_in" ON public.brands
  FOR SELECT TO authenticated
  USING (published = true AND public.can_see_institution(public.brand_institution_id(id)));

-- ---------------------------------------------------------------------------
-- 5) public_* market RPCs: same signatures, same columns; visible
--    institutions only. Bodies copied from their latest definitions
--    (overview/summary/recent_trades/rulings/company_profile:
--    20260925100000; candles: 20260926101100; instrument: 20260926101600;
--    public_shariah_gates: 20261101090000) with one added condition each.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.public_market_overview(_company_id uuid DEFAULT NULL)
RETURNS TABLE (
  symbol text,
  slug text,
  name_ar text,
  name_en text,
  sector text,
  asset_class text,
  company_id uuid,
  company_name_ar text,
  company_name_en text,
  reference_price numeric,
  last_price numeric,
  change_24h_pct numeric,
  volume_24h_units numeric,
  volume_24h_value numeric,
  trades_24h bigint,
  last_trade_at timestamptz,
  shariah_status text
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT r.symbol, r.slug, r.name_ar, r.name_en, r.sector, r.asset_class,
         r.company_id, r.company_name_ar, r.company_name_en,
         r.reference_price, r.last_price, r.change_24h_pct,
         r.volume_24h_units, r.volume_24h_value, r.trades_24h, r.last_trade_at,
         r.shariah_status
    FROM public.market_instrument_rows(_company_id, NULL) r
    WHERE public.can_see_institution(public.brand_institution_id(r.brand_id))
   ORDER BY r.symbol;
$$;

CREATE OR REPLACE FUNCTION public.public_market_summary()
RETURNS TABLE (
  listed_count bigint,
  trades_24h bigint,
  volume_24h_value numeric,
  last_trade_at timestamptz
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    (SELECT count(*) FROM public.brands b
      WHERE b.published AND public.can_see_institution(public.brand_institution_id(b.id))),
    (SELECT count(*)
       FROM public.trades t JOIN public.brands b ON b.symbol = t.symbol AND b.published
      WHERE t.created_at > now() - interval '24 hours'
        AND public.can_see_institution(public.brand_institution_id(b.id))),
    (SELECT COALESCE(round(sum(t.qty * t.price), 2), 0)
       FROM public.trades t JOIN public.brands b ON b.symbol = t.symbol AND b.published
      WHERE t.created_at > now() - interval '24 hours'
        AND public.can_see_institution(public.brand_institution_id(b.id))),
    (SELECT max(lt.created_at)
       FROM public.brands b
       CROSS JOIN LATERAL (
          SELECT t.created_at FROM public.trades t
          WHERE t.symbol = b.symbol
          ORDER BY t.created_at DESC, t.id DESC
          LIMIT 1
       ) lt
      WHERE b.published AND public.can_see_institution(public.brand_institution_id(b.id)));
$$;

CREATE OR REPLACE FUNCTION public.public_instrument(_slug text)
RETURNS TABLE (
  symbol text,
  slug text,
  name_ar text,
  name_en text,
  sector text,
  asset_class text,
  company_id uuid,
  company_name_ar text,
  company_name_en text,
  reference_price numeric,
  last_price numeric,
  change_24h_pct numeric,
  volume_24h_units numeric,
  volume_24h_value numeric,
  trades_24h bigint,
  last_trade_at timestamptz,
  shariah_status text,
  day_open numeric,
  day_high numeric,
  day_low numeric,
  band_reference numeric,
  band_low numeric,
  band_high numeric
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  WITH target AS (
    SELECT b.id, b.symbol
      FROM public.brands b
     WHERE b.published
       AND char_length(btrim(COALESCE(_slug, ''))) BETWEEN 1 AND 64
       AND (lower(b.slug) = lower(btrim(_slug)) OR b.symbol = upper(btrim(_slug)))
       AND public.can_see_institution(public.brand_institution_id(b.id))
     ORDER BY (lower(b.slug) = lower(btrim(_slug))) DESC, b.symbol
     LIMIT 1
  ), ref AS (
    -- The engine's anchor: previous close, else the listing reference price.
    SELECT public.band_reference_price(t.symbol) AS price FROM target t
  ), day AS (
    SELECT (array_agg(tr.price ORDER BY tr.created_at ASC, tr.id ASC))[1] AS open_price,
           max(tr.price) AS high_price,
           min(tr.price) AS low_price
      FROM public.trades tr
      JOIN target t ON t.symbol = tr.symbol
     WHERE tr.created_at >= (date_trunc('day', now() AT TIME ZONE 'Asia/Riyadh') AT TIME ZONE 'Asia/Riyadh')
  )
  SELECT r.symbol, r.slug, r.name_ar, r.name_en, r.sector, r.asset_class,
         r.company_id, r.company_name_ar, r.company_name_en,
         r.reference_price, r.last_price, r.change_24h_pct,
         r.volume_24h_units, r.volume_24h_value, r.trades_24h, r.last_trade_at,
         r.shariah_status,
         day.open_price, day.high_price, day.low_price,
         ref.price,
         -- Exactly the limit prices match_order accepts (band_tick_edges).
         CASE WHEN ref.price > 0 THEN (public.band_tick_edges(ref.price)).low_tick END,
         CASE WHEN ref.price > 0 THEN (public.band_tick_edges(ref.price)).high_tick END
    FROM target t
    CROSS JOIN LATERAL public.market_instrument_rows(NULL, t.id) r
    CROSS JOIN ref
    CROSS JOIN day;
$$;

CREATE OR REPLACE FUNCTION public.public_candles(_symbol text, _interval text DEFAULT '1d', _limit integer DEFAULT 200)
RETURNS TABLE (
  bucket_start timestamptz,
  open_price numeric,
  high_price numeric,
  low_price numeric,
  close_price numeric,
  volume_units numeric,
  trade_count bigint
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
SET jit = off
AS $$
  WITH RECURSIVE target AS (
    SELECT b.symbol,
           -- Asia/Riyadh has no DST: a trading day is exactly 24 hours.
           CASE WHEN _interval = '1h' THEN interval '1 hour' ELSE interval '24 hours' END AS step,
           LEAST(GREATEST(COALESCE(_limit, 200), 1), CASE WHEN _interval = '1h' THEN 500 ELSE 366 END) AS cap
      FROM public.brands b
     WHERE b.published
       AND _interval IN ('1h', '1d')
       AND char_length(btrim(COALESCE(_symbol, ''))) BETWEEN 1 AND 64
       AND b.symbol = upper(btrim(_symbol))
       AND public.can_see_institution(public.brand_institution_id(b.id))
  ), buckets AS (
    -- The newest bucket that has a trade, then each older one: one probe
    -- per bucket, at most `cap` buckets.
    SELECT nb.bucket, 1 AS n
      FROM target
      CROSS JOIN LATERAL (
        SELECT t.created_at FROM public.trades t
         WHERE t.symbol = target.symbol
         ORDER BY t.created_at DESC
         LIMIT 1
      ) latest
      CROSS JOIN LATERAL (
        SELECT CASE WHEN _interval = '1h'
                    THEN date_trunc('hour', latest.created_at AT TIME ZONE 'UTC') AT TIME ZONE 'UTC'
                    ELSE date_trunc('day', latest.created_at AT TIME ZONE 'Asia/Riyadh') AT TIME ZONE 'Asia/Riyadh'
               END AS bucket
      ) nb
    UNION ALL
    SELECT nb.bucket, bk.n + 1
      FROM buckets bk
      CROSS JOIN target
      CROSS JOIN LATERAL (
        SELECT t.created_at FROM public.trades t
         WHERE t.symbol = target.symbol AND t.created_at < bk.bucket
         ORDER BY t.created_at DESC
         LIMIT 1
      ) prev
      CROSS JOIN LATERAL (
        SELECT CASE WHEN _interval = '1h'
                    THEN date_trunc('hour', prev.created_at AT TIME ZONE 'UTC') AT TIME ZONE 'UTC'
                    ELSE date_trunc('day', prev.created_at AT TIME ZONE 'Asia/Riyadh') AT TIME ZONE 'Asia/Riyadh'
               END AS bucket
      ) nb
     WHERE bk.n < target.cap
  )
  SELECT bk.bucket, o.price, a.high_price, a.low_price, c.price, a.volume_units, a.trade_count
    FROM buckets bk
    CROSS JOIN target
    CROSS JOIN LATERAL (
      -- First trade of the bucket (time, then id: the old tie-break).
      SELECT t.price FROM public.trades t
       WHERE t.symbol = target.symbol AND t.created_at >= bk.bucket AND t.created_at < bk.bucket + target.step
       ORDER BY t.created_at ASC, t.id ASC
       LIMIT 1
    ) o
    CROSS JOIN LATERAL (
      SELECT t.price FROM public.trades t
       WHERE t.symbol = target.symbol AND t.created_at >= bk.bucket AND t.created_at < bk.bucket + target.step
       ORDER BY t.created_at DESC, t.id DESC
       LIMIT 1
    ) c
    CROSS JOIN LATERAL (
      SELECT max(t.price) AS high_price,
             min(t.price) AS low_price,
             sum(t.qty) AS volume_units,
             count(*) AS trade_count
        FROM public.trades t
       WHERE t.symbol = target.symbol
         AND t.created_at >= bk.bucket
         AND t.created_at < bk.bucket + target.step
    ) a
   ORDER BY bk.bucket ASC;
$$;

CREATE OR REPLACE FUNCTION public.public_recent_trades(_symbol text, _limit integer DEFAULT 20)
RETURNS TABLE (
  price numeric,
  qty numeric,
  traded_at timestamptz
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT t.price, t.qty, t.created_at
    FROM public.trades t
    JOIN public.brands b ON b.symbol = t.symbol AND b.published
   WHERE char_length(btrim(COALESCE(_symbol, ''))) BETWEEN 1 AND 64
     AND b.symbol = upper(btrim(_symbol))
     AND public.can_see_institution(public.brand_institution_id(b.id))
   ORDER BY t.created_at DESC, t.id DESC
   LIMIT LEAST(GREATEST(COALESCE(_limit, 20), 1), 50);
$$;

CREATE OR REPLACE FUNCTION public.public_shariah_rulings()
RETURNS TABLE (
  symbol text,
  slug text,
  name_ar text,
  name_en text,
  status text,
  reason text,
  effective_at timestamptz
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT b.symbol, b.slug, b.name_ar, b.name_en, d.status, d.reason, d.effective_at
    FROM public.brands b
    CROSS JOIN LATERAL (
      SELECT x.status, x.reason, x.effective_at
        FROM public.shariah_decisions x
       WHERE x.symbol = upper(btrim(b.symbol))
       ORDER BY x.effective_at DESC, x.created_at DESC, x.id DESC
       LIMIT 1
     ) d
   WHERE b.published
     AND public.can_see_institution(public.brand_institution_id(b.id))
   ORDER BY b.symbol
   LIMIT 1000;
$$;

CREATE OR REPLACE FUNCTION public.public_company_profile(_id uuid)
RETURNS TABLE (
  id uuid,
  name_ar text,
  name_en text,
  sector text
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT c.id, c.name_ar, c.name_en, c.sector
    FROM public.companies c
   WHERE c.id = _id
     AND public.can_see_institution(c.institution_id)
     AND EXISTS (SELECT 1 FROM public.brands b WHERE b.company_id = c.id AND b.published);
$$;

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
     AND public.can_see_institution(public.brand_institution_id(b.id))
   ORDER BY b.symbol;
$$;

-- ---------------------------------------------------------------------------
-- 6) Self-check (after the backfill).
-- ---------------------------------------------------------------------------
DO $$
DECLARE
  n int;
  fn text;
BEGIN
  SELECT count(*) INTO n FROM auth.users u
   WHERE NOT EXISTS (SELECT 1 FROM public.institution_members m WHERE m.user_id = u.id);
  IF n > 0 THEN
    RAISE EXCEPTION 'SCOPING_CHECK_FAILED: % users without an institution', n;
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE NOT tgisinternal
                  AND tgname = 'trg_auth_user_default_institution'
                  AND tgrelid = 'auth.users'::regclass) THEN
    RAISE EXCEPTION 'SCOPING_CHECK_FAILED: trg_auth_user_default_institution missing';
  END IF;

  FOREACH fn IN ARRAY ARRAY[
    'public.auth_user_default_institution()',
    'public.my_institution_ids()',
    'public.can_see_institution(uuid)',
    'public.brand_institution_id(uuid)',
    'public.symbol_institution_id(text)',
    'public.public_market_overview(uuid)',
    'public.public_market_summary()',
    'public.public_instrument(text)',
    'public.public_candles(text,text,integer)',
    'public.public_recent_trades(text,integer)',
    'public.public_shariah_rulings()',
    'public.public_company_profile(uuid)',
    'public.public_shariah_gates()'
  ] LOOP
    IF has_function_privilege('anon', fn, 'EXECUTE') THEN
      RAISE EXCEPTION 'SCOPING_CHECK_FAILED: anon can execute %', fn;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_proc p WHERE p.oid = to_regprocedure(fn)
                    AND p.prosecdef
                    AND p.proconfig @> ARRAY['search_path=public']::text[]) THEN
      RAISE EXCEPTION 'SCOPING_CHECK_FAILED: % not SECURITY DEFINER with pinned search_path', fn;
    END IF;
  END LOOP;

  FOREACH fn IN ARRAY ARRAY[
    'public.auth_user_default_institution()',
    'public.symbol_institution_id(text)'
  ] LOOP
    IF has_function_privilege('authenticated', fn, 'EXECUTE') THEN
      RAISE EXCEPTION 'SCOPING_CHECK_FAILED: authenticated can execute %', fn;
    END IF;
  END LOOP;

  IF NOT EXISTS (SELECT 1 FROM pg_policies
                  WHERE schemaname = 'public' AND tablename = 'brands'
                    AND policyname = 'brands_read_published_signed_in'
                    AND roles = ARRAY['authenticated']::name[]
                    AND qual LIKE '%can_see_institution%') THEN
    RAISE EXCEPTION 'SCOPING_CHECK_FAILED: brands_read_published_signed_in not scoped';
  END IF;
END $$;