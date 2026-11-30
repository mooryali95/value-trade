-- Phase 1: private lockdown. Anonymous (anon) loses every table, column,
-- sequence, function and policy path in schema public. Signed-in users
-- (authenticated) and service_role keep exactly the access they had.
-- Idempotent: safe to re-run. Apply byte-for-byte via Lovable after the
-- app code that reads as the signed-in user has merged.

-- (1) Tables and sequences ---------------------------------------------------
REVOKE ALL ON ALL TABLES IN SCHEMA public FROM anon;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM anon;

-- (2) Column grants (shariah_decisions, 20260925100000:444-446) + generic -----
DO $$
DECLARE r record;
BEGIN
  IF to_regclass('public.shariah_decisions') IS NOT NULL THEN
    REVOKE ALL ON TABLE public.shariah_decisions FROM anon;
    BEGIN
      REVOKE SELECT (id, symbol, status, reason, created_at, updated_at, effective_at)
        ON public.shariah_decisions FROM anon;
    EXCEPTION WHEN undefined_column THEN
      NULL; -- generic loop below covers whatever columns exist
    END;
  END IF;

  FOR r IN
    SELECT DISTINCT table_name, column_name, privilege_type
    FROM information_schema.column_privileges
    WHERE grantee = 'anon' AND table_schema = 'public'
  LOOP
    EXECUTE format('REVOKE %s (%I) ON public.%I FROM anon',
                   r.privilege_type, r.column_name, r.table_name);
  END LOOP;
END $$;

-- (3) brands: published rows readable by signed-in users only ---------------
DO $$
BEGIN
  IF to_regclass('public.brands') IS NOT NULL THEN
    DROP POLICY IF EXISTS "brands_public_read_published" ON public.brands;
    IF NOT EXISTS (
      SELECT 1 FROM pg_policies
      WHERE schemaname = 'public' AND tablename = 'brands'
        AND policyname = 'brands_read_published_signed_in'
    ) THEN
      CREATE POLICY "brands_read_published_signed_in" ON public.brands
        FOR SELECT TO authenticated USING (published = true);
    END IF;
  END IF;
END $$;

-- (4) Named market RPCs: signed-in + service_role only -----------------------
-- (5) service_role-only helpers ---------------------------------------------
DO $$
DECLARE
  f text;
  p regprocedure;
BEGIN
  FOREACH f IN ARRAY ARRAY[
    'public.public_market_overview(uuid)',
    'public.public_market_summary()',
    'public.public_instrument(text)',
    'public.public_candles(text,text,integer)',
    'public.public_recent_trades(text,integer)',
    'public.public_shariah_rulings()',
    'public.public_company_profile(uuid)',
    'public.get_order_book(text,integer)',
    'public.get_symbol_last_trade(text)'
  ] LOOP
    p := to_regprocedure(f);
    IF p IS NOT NULL AND EXISTS (SELECT 1 FROM pg_proc WHERE oid = p) THEN
      EXECUTE format('REVOKE EXECUTE ON FUNCTION %s FROM PUBLIC, anon', p);
      EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated, service_role', p);
    END IF;
  END LOOP;

  FOREACH f IN ARRAY ARRAY[
    'public.search_companies_public(text)',
    'public.get_company_by_slug_public(text)',
    'public.check_access_request_status(uuid,text)',
    'public.check_access_request_status_ref(text,text)'
  ] LOOP
    p := to_regprocedure(f);
    IF p IS NOT NULL AND EXISTS (SELECT 1 FROM pg_proc WHERE oid = p) THEN
      EXECUTE format('REVOKE EXECUTE ON FUNCTION %s FROM PUBLIC, anon, authenticated', p);
      EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', p);
    END IF;
  END LOOP;
END $$;

-- (6) Generic function loop: remove anon only, keep everyone else identical --
-- When anon reached a routine only through PUBLIC, PUBLIC is revoked and
-- authenticated / service_role are re-granted EXECUTE directly if
-- has_function_privilege() said they could execute it before. That check
-- counts PUBLIC and role inheritance, so every role that could call the
-- routine before (including via PUBLIC) keeps calling it: effective access
-- for authenticated and service_role is unchanged; only anon loses it.
-- Aggregates and window functions (prokind 'a'/'w') are out of scope here and
-- in the self-check (12): PostgREST cannot call them as RPCs.
DO $$
DECLARE
  r record;
  b_auth boolean;
  b_srv boolean;
BEGIN
  FOR r IN
    SELECT p.oid, p.oid::regprocedure AS sig
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.prokind IN ('f', 'p')
      AND p.prorettype NOT IN ('trigger'::regtype, 'event_trigger'::regtype)
      AND NOT EXISTS (
        SELECT 1 FROM pg_depend d
        WHERE d.classid = 'pg_proc'::regclass AND d.objid = p.oid AND d.deptype = 'e'
      )
  LOOP
    EXECUTE format('REVOKE EXECUTE ON ROUTINE %s FROM anon', r.sig);
    IF has_function_privilege('anon', r.oid, 'EXECUTE') THEN
      -- anon still reaches it through PUBLIC: capture, revoke PUBLIC, re-grant.
      b_auth := has_function_privilege('authenticated', r.oid, 'EXECUTE');
      b_srv  := has_function_privilege('service_role', r.oid, 'EXECUTE');
      EXECUTE format('REVOKE EXECUTE ON ROUTINE %s FROM PUBLIC', r.sig);
      IF b_auth THEN
        EXECUTE format('GRANT EXECUTE ON ROUTINE %s TO authenticated', r.sig);
      END IF;
      IF b_srv THEN
        EXECUTE format('GRANT EXECUTE ON ROUTINE %s TO service_role', r.sig);
      END IF;
    END IF;
  END LOOP;
END $$;

-- (7) RLS helpers stay callable by signed-in users ---------------------------
DO $$
DECLARE r record;
BEGIN
  FOR r IN
    SELECT p.oid::regprocedure AS sig
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname IN ('has_role', 'is_platform_admin')
  LOOP
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated, service_role', r.sig);
  END LOOP;
END $$;

-- (8) Policies ---------------------------------------------------------------
DO $$
DECLARE r record;
BEGIN
  IF to_regclass('public.rate_limits') IS NOT NULL THEN
    DROP POLICY IF EXISTS "rate_limits_no_client_access" ON public.rate_limits;
    CREATE POLICY "rate_limits_no_client_access" ON public.rate_limits
      FOR ALL TO authenticated USING (false) WITH CHECK (false);
  END IF;

  FOR r IN
    SELECT schemaname, tablename, policyname
    FROM pg_policies
    WHERE schemaname = 'public'
      AND (tablename, policyname) IN (
        ('email_send_log', 'Service role can read send log'),
        ('email_send_log', 'Service role can insert send log'),
        ('email_send_log', 'Service role can update send log'),
        ('email_send_state', 'Service role can manage send state'),
        ('suppressed_emails', 'Service role can read suppressed emails'),
        ('suppressed_emails', 'Service role can insert suppressed emails'),
        ('email_unsubscribe_tokens', 'Service role can read tokens'),
        ('email_unsubscribe_tokens', 'Service role can insert tokens'),
        ('email_unsubscribe_tokens', 'Service role can mark tokens as used')
      )
  LOOP
    EXECUTE format('ALTER POLICY %I ON %I.%I TO service_role',
                   r.policyname, r.schemaname, r.tablename);
  END LOOP;

  FOR r IN
    SELECT schemaname, tablename, policyname
    FROM pg_policies
    WHERE schemaname = 'public' AND roles && ARRAY['public', 'anon']::name[]
  LOOP
    EXECUTE format('ALTER POLICY %I ON %I.%I TO authenticated',
                   r.policyname, r.schemaname, r.tablename);
  END LOOP;
END $$;

-- (9) Default privileges for future objects ----------------------------------
DO $$
BEGIN
  BEGIN
    ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON TABLES FROM anon;
    ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON SEQUENCES FROM anon;
    ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON FUNCTIONS FROM anon;
  EXCEPTION WHEN insufficient_privilege OR undefined_object THEN
    RAISE WARNING 'DEFAULT_PRIVS_SKIPPED postgres: %', SQLERRM;
  END;

  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'supabase_admin') THEN
    BEGIN
      ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public REVOKE ALL ON TABLES FROM anon;
      ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public REVOKE ALL ON SEQUENCES FROM anon;
      ALTER DEFAULT PRIVILEGES FOR ROLE supabase_admin IN SCHEMA public REVOKE ALL ON FUNCTIONS FROM anon;
    EXCEPTION WHEN insufficient_privilege OR undefined_object THEN
      RAISE WARNING 'DEFAULT_PRIVS_SKIPPED supabase_admin: %', SQLERRM;
    END;
  END IF;
END $$;

-- (10) Storage (guarded) -----------------------------------------------------
DO $$
DECLARE r record;
BEGIN
  IF to_regclass('storage.buckets') IS NOT NULL THEN
    BEGIN
      INSERT INTO storage.buckets (id, name, public)
      VALUES ('submission-docs', 'submission-docs', false)
      ON CONFLICT (id) DO UPDATE SET public = false;
    EXCEPTION WHEN insufficient_privilege THEN
      RAISE WARNING 'STORAGE_BUCKET_SKIPPED: make sure the bucket submission-docs is private';
    END;
    BEGIN
      REVOKE ALL ON TABLE storage.buckets FROM anon;
    EXCEPTION WHEN insufficient_privilege THEN
      RAISE WARNING 'STORAGE_GRANT_SKIPPED storage.buckets: %', SQLERRM;
    END;
  END IF;

  IF to_regclass('storage.objects') IS NOT NULL THEN
    BEGIN
      REVOKE ALL ON TABLE storage.objects FROM anon;
    EXCEPTION WHEN insufficient_privilege THEN
      RAISE WARNING 'STORAGE_GRANT_SKIPPED storage.objects: %', SQLERRM;
    END;
    FOR r IN
      SELECT policyname FROM pg_policies
      WHERE schemaname = 'storage' AND tablename = 'objects'
        AND roles && ARRAY['public', 'anon']::name[]
    LOOP
      BEGIN
        EXECUTE format('ALTER POLICY %I ON storage.objects TO authenticated', r.policyname);
      EXCEPTION WHEN insufficient_privilege THEN
        RAISE WARNING 'STORAGE_POLICY_SKIPPED %: %', r.policyname, SQLERRM;
      END;
    END LOOP;
  END IF;
END $$;

-- (11) shariah_decision_audit: platform_admin or scoped shariah_board --------
DO $$
BEGIN
  IF to_regclass('public.shariah_decision_audit') IS NOT NULL THEN
    DROP POLICY IF EXISTS "audit_read_scoped_shariah_board" ON public.shariah_decision_audit;
    DROP POLICY IF EXISTS "audit_read_admin_or_scoped_board" ON public.shariah_decision_audit;
    IF to_regprocedure('public.shariah_decision_is_mine(uuid)') IS NOT NULL THEN
      CREATE POLICY "audit_read_admin_or_scoped_board" ON public.shariah_decision_audit
        FOR SELECT TO authenticated
        USING (
          public.has_role(auth.uid(), 'platform_admin')
          OR (
            public.has_role(auth.uid(), 'shariah_board')
            AND (changed_by = auth.uid() OR public.shariah_decision_is_mine(decision_id))
          )
        );
    ELSE
      CREATE POLICY "audit_read_admin_or_scoped_board" ON public.shariah_decision_audit
        FOR SELECT TO authenticated
        USING (
          public.has_role(auth.uid(), 'platform_admin')
          OR (public.has_role(auth.uid(), 'shariah_board') AND changed_by = auth.uid())
        );
    END IF;
  END IF;
END $$;

-- (12) Self-check -------------------------------------------------------------
DO $$
DECLARE
  n int;
  r record;
BEGIN
  SELECT count(*) INTO n
  FROM pg_class c JOIN pg_namespace ns ON ns.oid = c.relnamespace
  WHERE ns.nspname = 'public' AND c.relkind IN ('r', 'v', 'm', 'p', 'f')
    AND (has_table_privilege('anon', c.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
         OR has_any_column_privilege('anon', c.oid, 'SELECT,INSERT,UPDATE,REFERENCES'));
  IF n > 0 THEN
    RAISE EXCEPTION 'PRIVATE_LOCKDOWN_FAILED: anon has table/column privilege on % relations', n;
  END IF;

  SELECT count(*) INTO n FROM information_schema.column_privileges
  WHERE grantee = 'anon' AND table_schema = 'public';
  IF n > 0 THEN
    RAISE EXCEPTION 'PRIVATE_LOCKDOWN_FAILED: % anon column grants remain', n;
  END IF;

  SELECT count(*) INTO n
  FROM pg_class c JOIN pg_namespace ns ON ns.oid = c.relnamespace
  WHERE ns.nspname = 'public' AND c.relkind = 'S'
    AND CASE WHEN c.relkind = 'S' THEN has_sequence_privilege('anon', c.oid, 'USAGE,SELECT,UPDATE') ELSE false END;
  IF n > 0 THEN
    RAISE EXCEPTION 'PRIVATE_LOCKDOWN_FAILED: anon has privilege on % sequences', n;
  END IF;

  SELECT count(*) INTO n
  FROM pg_proc p JOIN pg_namespace ns ON ns.oid = p.pronamespace
  WHERE ns.nspname = 'public'
    AND p.prokind IN ('f', 'p')  -- same scope as step (6); aggregates/window fns are not API-callable via PostgREST
    AND p.prorettype NOT IN ('trigger'::regtype, 'event_trigger'::regtype)
    AND NOT EXISTS (
      SELECT 1 FROM pg_depend d
      WHERE d.classid = 'pg_proc'::regclass AND d.objid = p.oid AND d.deptype = 'e'
    )
    AND has_function_privilege('anon', p.oid, 'EXECUTE');
  IF n > 0 THEN
    RAISE EXCEPTION 'PRIVATE_LOCKDOWN_FAILED: anon can execute % functions', n;
  END IF;

  SELECT count(*) INTO n FROM pg_policies
  WHERE schemaname = 'public' AND roles && ARRAY['public', 'anon']::name[];
  IF n > 0 THEN
    RAISE EXCEPTION 'PRIVATE_LOCKDOWN_FAILED: % public-schema policies still target anon/public', n;
  END IF;

  FOR r IN
    SELECT p.oid, p.oid::regprocedure AS sig
    FROM pg_proc p JOIN pg_namespace ns ON ns.oid = p.pronamespace
    WHERE ns.nspname = 'public' AND p.proname IN ('has_role', 'is_platform_admin')
  LOOP
    IF NOT has_function_privilege('authenticated', r.oid, 'EXECUTE') THEN
      RAISE EXCEPTION 'PRIVATE_LOCKDOWN_FAILED: authenticated cannot execute %', r.sig;
    END IF;
  END LOOP;
END $$;
