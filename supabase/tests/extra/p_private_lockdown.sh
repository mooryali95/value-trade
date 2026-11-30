# shellcheck shell=bash
# Phase 1 private lockdown (20261015090000_private_lockdown_anon.sql). Sourced
# by supabase/tests/security.sh with every helper in scope.
#
#   L1  anon holds no table, column, sequence, function or policy path in public
#   L2  the lockdown self-check passes and the migration re-applies cleanly
#   L3  a table created after the migration is not readable by anon
#   L4  rate_limits policy is TO authenticated; email policies are service_role
#   L5  shariah_decision_audit: platform_admin reads all, shariah_board only
#       rows it changed or decisions that are its own, others nothing

section "L1 anon is locked out of schema public"
su_eq "anon has no table/column privilege on any public relation" "0" \
  "SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='public' AND c.relkind IN ('r','v','m','p','f') AND (has_table_privilege('anon', c.oid, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') OR has_any_column_privilege('anon', c.oid, 'SELECT,INSERT,UPDATE,REFERENCES'));"
su_eq "no anon column grant is left (shariah_decisions included)" "0" \
  "SELECT count(*) FROM information_schema.column_privileges WHERE grantee='anon' AND table_schema='public';"
su_eq "anon has no privilege on any public sequence" "0" \
  "SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='public' AND c.relkind='S' AND CASE WHEN c.relkind = 'S' THEN has_sequence_privilege('anon', c.oid, 'USAGE,SELECT,UPDATE') ELSE false END;"
su_eq "anon can execute no public function" "0" \
  "SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.prokind IN ('f','p') AND p.prorettype NOT IN ('trigger'::regtype,'event_trigger'::regtype) AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.classid='pg_proc'::regclass AND d.objid=p.oid AND d.deptype='e') AND has_function_privilege('anon', p.oid, 'EXECUTE');"
su_eq "no public-schema policy targets anon or PUBLIC" "0" \
  "SELECT count(*) FROM pg_policies WHERE schemaname='public' AND roles && ARRAY['public','anon']::name[];"
expect_err "anon cannot read brands" anon "permission denied" "SELECT count(*) FROM public.brands;"
expect_err "anon cannot read the Shariah rulings columns it used to see" anon "permission denied" "SELECT id, symbol, status FROM public.shariah_decisions LIMIT 1;"
for fn in "public_market_overview()" "public_market_summary()" "public_instrument('tsta')" "public_candles('TSTA','1d',1)" "public_recent_trades('TSTA',1)" "public_shariah_rulings()" "get_order_book('TSTA',1)" "get_symbol_last_trade('TSTA')"; do
  expect_err "anon cannot call $fn" anon "permission denied" "SELECT count(*) FROM public.$fn;"
  expect_ok "a signed-in user without roles can call $fn" "$CAROL" "SELECT count(*) FROM public.$fn;"
done
expect_ok "signed-in users keep the RLS helper has_role" "$CAROL" "SELECT public.has_role(auth.uid(), 'trader');"
su_eq "service-only access-request helpers are not callable by signed-in users" "0" \
  "SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname IN ('search_companies_public','get_company_by_slug_public','check_access_request_status','check_access_request_status_ref') AND (has_function_privilege('authenticated', p.oid, 'EXECUTE') OR has_function_privilege('anon', p.oid, 'EXECUTE'));"

su_eq "anon cannot INSERT into access_requests (request-access goes through the server)" "f" \
  "SELECT has_table_privilege('anon','public.access_requests','INSERT');"
su_eq "anon keeps schema USAGE on public (allowed; no object behind it)" "t" \
  "SELECT has_schema_privilege('anon','public','USAGE');"
expect_err "anon cannot insert an access request directly" anon "permission denied" \
  "INSERT INTO public.access_requests (email, full_name, join_method, new_company_name_ar, new_company_name_en) VALUES ('l@b.c','L','new_company','x','y');"

section "L1b signed-in users keep the RPCs and RLS helpers they had"
for fn in has_role is_platform_admin has_company_role is_company_member is_company_owner shariah_decision_is_mine public_market_overview public_market_summary public_instrument public_candles public_recent_trades public_shariah_rulings public_company_profile get_order_book get_symbol_last_trade; do
  # is_platform_admin is optional: only checked when the function exists.
  L_FN=$(su "SELECT coalesce(bool_and(has_function_privilege('authenticated', p.oid, 'EXECUTE'))::text, 'absent') FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname='$fn';")
  if [ "$fn" = is_platform_admin ] && [ "$L_FN" = absent ]; then ok "authenticated EXECUTE on $fn (function absent, skipped)"; continue; fi
  check "authenticated keeps EXECUTE on $fn" "$L_FN" "true"
done
su_eq "locked functions stay locked: product_submissions_guard not executable by authenticated" "f" \
  "SELECT has_function_privilege('authenticated','public.product_submissions_guard()','EXECUTE');"
# Earlier extra suites may unpublish TSTA, so compare with the published set.
L_PUB=$(su "SELECT count(*) FROM public.brands WHERE published;")
expect_eq "RLS read through a has_role policy: a signed-in user without roles reads every published brand" "$CAROL" "$L_PUB" \
  "SELECT count(*) FROM public.brands WHERE published;"
expect_ok "RLS read through a has_role policy: platform_admin reads shariah_decision_audit" "$ADMIN" \
  "SELECT count(*) FROM public.shariah_decision_audit;"

section "L1c storage (skipped when the storage schema is absent)"
if [ "$(su "SELECT to_regclass('storage.buckets') IS NOT NULL;")" = "t" ]; then
  su_eq "no public storage bucket" "0" "SELECT count(*) FROM storage.buckets WHERE public;"
  su_eq "no storage.objects policy targets anon or PUBLIC" "0" \
    "SELECT count(*) FROM pg_policies WHERE schemaname='storage' AND tablename='objects' AND roles && ARRAY['public','anon']::name[];"
else
  ok "storage schema absent: storage checks skipped"
fi

section "L2 the lockdown migration re-applies (self-check passes)"
L_MIG=$(ls "$REPO"/supabase/migrations/*_private_lockdown_anon.sql 2>/dev/null | head -1)
if [ -n "$L_MIG" ] && out=$("${PSQL[@]}" -1 -f "$L_MIG" 2>&1 >/dev/null) && ! grep -q "PRIVATE_LOCKDOWN_FAILED" <<<"$out"; then ok "private_lockdown_anon re-applies with its self-check green"
else bad "private_lockdown_anon re-applies with its self-check green" "${L_MIG:-*_private_lockdown_anon.sql not found} ${out:-}"; fi
L_OUT=$(su "CREATE AGGREGATE public.zz_lockdown_probe_agg(int) (SFUNC = int4pl, STYPE = int);")
L_OUT2=$("${PSQL[@]}" -1 -f "$L_MIG" 2>&1 >/dev/null)
su "DROP AGGREGATE IF EXISTS public.zz_lockdown_probe_agg(int);" >/dev/null
if grep -q "PRIVATE_LOCKDOWN_FAILED" <<<"$L_OUT2"; then bad "a public aggregate executable by PUBLIC does not trip the self-check" "$L_OUT $L_OUT2"
else ok "a public aggregate executable by PUBLIC does not trip the self-check"; fi

section "L3 default privileges: future tables are not readable by anon"
su "CREATE TABLE public.zz_lockdown_probe (id int);" >/dev/null
su_eq "a table created after the migration is not readable by anon" "false|false" \
  "SELECT has_table_privilege('anon','public.zz_lockdown_probe','SELECT') || '|' || has_table_privilege('anon','public.zz_lockdown_probe','INSERT');"
su "DROP TABLE public.zz_lockdown_probe;" >/dev/null

section "L4 policy roles"
su_eq "rate_limits policy is TO authenticated (deny-all)" "{authenticated}" \
  "SELECT roles::text FROM pg_policies WHERE schemaname='public' AND tablename='rate_limits' AND policyname='rate_limits_no_client_access';"
su_eq "email service policies are TO service_role only" "0" \
  "SELECT count(*) FROM pg_policies WHERE schemaname='public' AND tablename IN ('email_send_log','email_send_state','suppressed_emails','email_unsubscribe_tokens') AND policyname LIKE 'Service role%' AND roles <> ARRAY['service_role']::name[];"
expect_err "anon cannot read suppressed_emails" anon "permission denied|does not exist" "SELECT count(*) FROM public.suppressed_emails;"

section "L5 shariah_decision_audit read scope"
L_BOARD1=$(newuser l_board1@test.local); L_BOARD2=$(newuser l_board2@test.local)
su "INSERT INTO public.user_roles (user_id, role) VALUES ('$L_BOARD1','shariah_board'), ('$L_BOARD2','shariah_board');" >/dev/null
# as <uuid>: switch to that signed-in user inside the current transaction.
l_as() { printf "RESET ROLE; SET LOCAL ROLE authenticated; SELECT set_config('request.jwt.claims','{\"sub\":\"%s\",\"role\":\"authenticated\"}',true);\n" "$1"; }
L_RES=$("${PSQL[@]}" 2>&1 <<SQL
BEGIN;
SET LOCAL session_replication_role = replica;
INSERT INTO public.shariah_decisions (id, symbol, status, reviewer_id) VALUES
  ('00000000-0000-4000-8000-00000000a001','TSTA','halal','$L_BOARD1'),
  ('00000000-0000-4000-8000-00000000a002','TSTA','halal',NULL);
INSERT INTO public.shariah_decision_audit (decision_id, new_status, changed_by) VALUES
  ('00000000-0000-4000-8000-00000000a001','halal',NULL),
  ('00000000-0000-4000-8000-00000000a002','halal','$L_BOARD2'),
  ('00000000-0000-4000-8000-00000000a002','halal',NULL);
SET LOCAL session_replication_role = origin;
\\o /dev/null
SELECT count(*) AS l_total FROM public.shariah_decision_audit \\gset
$(l_as "$ADMIN")
SELECT count(*) AS l_admin FROM public.shariah_decision_audit \\gset
$(l_as "$L_BOARD1")
SELECT count(*) AS l_b1 FROM public.shariah_decision_audit WHERE decision_id IN ('00000000-0000-4000-8000-00000000a001','00000000-0000-4000-8000-00000000a002') \\gset
$(l_as "$L_BOARD2")
SELECT count(*) AS l_b2 FROM public.shariah_decision_audit WHERE decision_id IN ('00000000-0000-4000-8000-00000000a001','00000000-0000-4000-8000-00000000a002') \\gset
$(l_as "$CAROL")
SELECT count(*) AS l_none FROM public.shariah_decision_audit \\gset
\\o
SELECT (:l_admin = :l_total) || '|' || :l_b1 || '|' || :l_b2 || '|' || :l_none;
ROLLBACK;
SQL
)
check "audit: admin reads all, board reads own decisions (1) / own changes (1), others none" "$(tail -1 <<<"$L_RES")" "true|1|1|0"
