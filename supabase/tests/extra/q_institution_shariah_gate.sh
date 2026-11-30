# shellcheck shell=bash
# Phase 2 institution tenancy + Shariah gate (20261020090000..090300). Sourced
# by supabase/tests/security.sh with every helper in scope.
#
#   Q1  backfill + sync: default institution, companies.institution_id, and
#       institution_members kept in sync by company_members / user_roles
#   Q2  RLS and grants: own-institution read only, anon nothing, gate and
#       trigger functions not executable by API roles, API callers cannot
#       pick an institution or opt out of Shariah review
#   Q3  shariah_gate matrix (mode x required x ruling = 24) + fallbacks
#   Q4  couplings (match_order, set_instrument_published, shariah_decisions
#       enforcement) under mandatory, disabled and optional
#   Q5  parity: default institution unchanged, gate == legacy check
# Every write that would leak into later suites runs in a rolled-back
# transaction; the settings touched here are restored at the end.

QDEF=00000000-0000-0000-0000-000000000001
# qr <anon|service|uuid> <sql>: like q, but the transaction is rolled back.
qr() {
  local who=$1 sql=$2 pre
  case "$who" in
    anon) pre="SET LOCAL ROLE anon; SELECT set_config('request.jwt.claims','{\"role\":\"anon\"}',true);";;
    service) pre="SET LOCAL ROLE service_role; SELECT set_config('request.jwt.claims','{\"role\":\"service_role\"}',true);";;
    *) pre="SET LOCAL ROLE authenticated; SELECT set_config('request.jwt.claims','{\"sub\":\"$who\",\"role\":\"authenticated\",\"email\":\"$who@test.local\"}',true);";;
  esac
  printf 'BEGIN;\n\\o /dev/null\n%s\n\\o\n%s\nROLLBACK;\n' "$pre" "$sql" | "${PSQL[@]}" 2>&1
}
# sur <sql>: superuser script in a rolled-back transaction (role switches allowed).
sur() { printf 'BEGIN;\n%s\nROLLBACK;\n' "$1" | "${PSQL[@]}" 2>&1; }
qset() { su "UPDATE public.institution_shariah_settings SET mode='$2', trading_effect='${3:-block_buys}' WHERE institution_id='$1';" >/dev/null; }

# Earlier extra suites re-apply older migrations (match_order,
# set_instrument_published); re-apply the Phase 2 files so the database is in
# its production state. This also proves they are idempotent.
for mig in institutions_tenancy institution_shariah_settings shariah_gate shariah_gate_couplings; do
  f=$(ls "$REPO"/supabase/migrations/*_"$mig".sql 2>/dev/null | head -1)
  if [ -n "$f" ] && out=$("${PSQL[@]}" -1 -f "$f" 2>&1 >/dev/null); then ok "re-apply $mig"
  else bad "re-apply $mig" "${f:-$mig not found} ${out:-}"; fi
done

section "Q1 institutions: backfill and sync"
su_eq "default institution exists" "1" "SELECT count(*) FROM public.institutions WHERE id='$QDEF';"
su_eq "every company has an institution (default for all pre-existing)" "0|0" \
  "SELECT (SELECT count(*) FROM public.companies WHERE institution_id IS NULL) || '|' || (SELECT count(*) FROM public.companies c WHERE NOT EXISTS (SELECT 1 FROM public.institutions i WHERE i.id=c.institution_id));"
su_eq "companies.institution_id is NOT NULL with an FK" "NO|1" \
  "SELECT (SELECT is_nullable FROM information_schema.columns WHERE table_schema='public' AND table_name='companies' AND column_name='institution_id') || '|' || (SELECT count(*) FROM pg_constraint WHERE conname='companies_institution_id_fkey');"
su_eq "default institution Shariah settings are mandatory/block_buys" "mandatory|true|block_buys|12" \
  "SELECT mode || '|' || default_required || '|' || trading_effect || '|' || rescreen_interval_months FROM public.institution_shariah_settings WHERE institution_id='$QDEF';"
su_eq "every brand and submission is shariah_required" "0|0" \
  "SELECT (SELECT count(*) FROM public.brands WHERE NOT shariah_required) || '|' || (SELECT count(*) FROM public.product_submissions WHERE NOT shariah_required);"
su_eq "platform_admin (created after the migration) is an institution admin" "admin" \
  "SELECT role FROM public.institution_members WHERE institution_id='$QDEF' AND user_id='$ADMIN';"
su_eq "company member (created after the migration) is an institution member" "member" \
  "SELECT role FROM public.institution_members WHERE institution_id='$QDEF' AND user_id='$VIEWER';"
su_eq "no company member is missing from its institution" "0" \
  "SELECT count(*) FROM public.company_members cm JOIN public.companies c ON c.id=cm.company_id WHERE NOT EXISTS (SELECT 1 FROM public.institution_members im WHERE im.institution_id=c.institution_id AND im.user_id=cm.user_id);"
su_eq "no platform_admin is missing from the default institution as admin" "0" \
  "SELECT count(*) FROM public.user_roles ur WHERE ur.role='platform_admin' AND NOT EXISTS (SELECT 1 FROM public.institution_members im WHERE im.institution_id='$QDEF' AND im.user_id=ur.user_id AND im.role='admin');"
Q_NEWADM=$(newuser q_newadmin@test.local)
# 20261101090100 puts every new auth user in the default institution
# (trg_auth_user_default_institution); these slice-1 checks start from a user
# without memberships.
su "DELETE FROM public.institution_members WHERE user_id='$Q_NEWADM';" >/dev/null
su "INSERT INTO public.user_roles (user_id, role) VALUES ('$Q_NEWADM','trader');" >/dev/null
su_eq "a non-admin role does not create an institution membership" "0" \
  "SELECT count(*) FROM public.institution_members WHERE user_id='$Q_NEWADM';"
su "INSERT INTO public.user_roles (user_id, role) VALUES ('$Q_NEWADM','platform_admin');" >/dev/null
su_eq "a new platform_admin role syncs to institution admin" "admin" \
  "SELECT role FROM public.institution_members WHERE institution_id='$QDEF' AND user_id='$Q_NEWADM';"

# Second institution with its own company, member and settings.
QI2=$(su "INSERT INTO public.institutions (slug, name_ar, name_en) VALUES ('q-inst2','مؤسسة٢','Inst 2') ON CONFLICT (slug) DO UPDATE SET name_en=EXCLUDED.name_en RETURNING id;" | head -1)
su "INSERT INTO public.institution_shariah_settings (institution_id, mode) VALUES ('$QI2','mandatory') ON CONFLICT (institution_id) DO UPDATE SET mode='mandatory', trading_effect='block_buys';" >/dev/null
Q_I2U=$(newuser q_i2user@test.local)
su "DELETE FROM public.institution_members WHERE user_id='$Q_I2U';" >/dev/null
QCO2=$(q service "INSERT INTO public.companies (slug, name_ar, name_en, created_by, institution_id) VALUES ('q-co2','q','Q Co2','$Q_I2U','$QI2') RETURNING id;")
check "service_role insert keeps the requested institution" "$(su "SELECT institution_id FROM public.companies WHERE id='$QCO2';")" "$QI2"
su "INSERT INTO public.company_members (company_id, user_id, role) VALUES ('$QCO2','$Q_I2U','viewer') ON CONFLICT DO NOTHING;" >/dev/null
su_eq "a new company_members row syncs to the company's institution" "member" \
  "SELECT role FROM public.institution_members WHERE institution_id='$QI2' AND user_id='$Q_I2U';"
su_eq "the inst2 member is not added to the default institution" "0" \
  "SELECT count(*) FROM public.institution_members WHERE institution_id='$QDEF' AND user_id='$Q_I2U';"

section "Q2 RLS and grants"
expect_eq "default member reads only its own institution" "$VIEWER" "$QDEF" "SELECT string_agg(id::text, ',') FROM public.institutions;"
expect_eq "inst2 member reads only inst2" "$Q_I2U" "$QI2" "SELECT string_agg(id::text, ',') FROM public.institutions;"
expect_eq "default member cannot read inst2 or its settings or members" "$VIEWER" "0|0|0" \
  "SELECT (SELECT count(*) FROM public.institutions WHERE id='$QI2') || '|' || (SELECT count(*) FROM public.institution_shariah_settings WHERE institution_id='$QI2') || '|' || (SELECT count(*) FROM public.institution_members WHERE institution_id='$QI2');"
expect_eq "inst2 member cannot read the default institution's settings" "$Q_I2U" "0|1" \
  "SELECT (SELECT count(*) FROM public.institution_shariah_settings WHERE institution_id='$QDEF') || '|' || (SELECT count(*) FROM public.institution_shariah_settings WHERE institution_id='$QI2');"
expect_eq "a plain member sees only its own membership row" "$VIEWER" "1" "SELECT count(*) FROM public.institution_members;"
Q_NOMEM=$(newuser q_nomember@test.local)
su "DELETE FROM public.institution_members WHERE user_id='$Q_NOMEM';" >/dev/null
expect_eq "a signed-in user with no membership reads no institution" "$Q_NOMEM" "0|0" \
  "SELECT (SELECT count(*) FROM public.institutions) || '|' || (SELECT count(*) FROM public.institution_shariah_settings);"
expect_eq "platform_admin reads every institution" "$ADMIN" "t" "SELECT count(*) >= 2 FROM public.institutions;"
expect_eq "is_institution_member is caller-scoped" "$Q_I2U" "true|false" \
  "SELECT public.is_institution_member('$QI2') || '|' || public.is_institution_member('$QDEF');"
for t in institutions institution_members institution_shariah_settings; do
  expect_err "anon cannot read $t" anon "permission denied" "SELECT count(*) FROM public.$t;"
  expect_err "authenticated cannot write $t" "$ADMIN" "permission denied" "DELETE FROM public.$t;"
done
su_eq "anon has no privilege on the new tables" "0" \
  "SELECT count(*) FROM unnest(ARRAY['public.institutions','public.institution_members','public.institution_shariah_settings']) t WHERE has_table_privilege('anon', t::regclass, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER');"
su_eq "no policy on the new tables targets anon or PUBLIC" "0" \
  "SELECT count(*) FROM pg_policies WHERE schemaname='public' AND tablename IN ('institutions','institution_members','institution_shariah_settings') AND roles && ARRAY['public','anon']::name[];"
Q_LOCKED="'shariah_gate','shariah_gate_symbol','shariah_buy_blocked','shariah_buy_blocked_symbol','_shariah_map','_shariah_brand_policy','companies_institution_guard','company_members_sync_institution','user_roles_sync_institution','product_submissions_shariah_required_guard','default_institution_id'"
su_eq "gate and trigger functions exist (11)" "11" \
  "SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname IN ($Q_LOCKED);"
su_eq "anon and authenticated have no EXECUTE on gate and trigger functions" "0" \
  "SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname IN ($Q_LOCKED) AND (has_function_privilege('anon', p.oid, 'EXECUTE') OR has_function_privilege('authenticated', p.oid, 'EXECUTE'));"
expect_err "authenticated cannot call shariah_gate" "$ADMIN" "permission denied" "SELECT public.shariah_gate(gen_random_uuid());"
expect_err "anon cannot call shariah_gate_symbol" anon "permission denied" "SELECT public.shariah_gate_symbol('TSTA');"
su_eq "is_institution_member / is_institution_admin take one uuid (documented departure)" "is_institution_admin(uuid)|is_institution_member(uuid)" \
  "SELECT string_agg(p.oid::regprocedure::text, '|' ORDER BY p.proname) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname IN ('is_institution_member','is_institution_admin');"
su_eq "helpers: SECURITY DEFINER, STABLE, pinned search_path, authenticated yes, anon no" "2|2|2|2|0" \
  "SELECT count(*) FILTER (WHERE p.prosecdef) || '|' || count(*) FILTER (WHERE p.provolatile='s') || '|' || count(*) FILTER (WHERE p.proconfig IS NOT NULL AND array_to_string(p.proconfig, ',') LIKE 'search_path=%') || '|' || count(*) FILTER (WHERE has_function_privilege('authenticated', p.oid, 'EXECUTE')) || '|' || count(*) FILTER (WHERE has_function_privilege('anon', p.oid, 'EXECUTE')) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname IN ('is_institution_member','is_institution_admin');"
expect_eq "authenticated submission with shariah_required=false stores true" "$OWNER" "t" \
  "INSERT INTO public.product_submissions (company_id, submitted_by, asset_class, symbol, name_ar, name_en, shariah_required) VALUES ('$CO',auth.uid(),'brand','QSRF','q','q',false) RETURNING shariah_required;"
su "DELETE FROM public.product_submissions WHERE symbol='QSRF';" >/dev/null 2>&1
expect_eq "service_role submission may store shariah_required=false" service "f" \
  "INSERT INTO public.product_submissions (company_id, submitted_by, asset_class, symbol, name_ar, name_en, shariah_required) VALUES ('$CO','$OWNER','brand','QSRS','q','q',false) RETURNING shariah_required;"
su "DELETE FROM public.product_submissions WHERE symbol='QSRS';" >/dev/null 2>&1
out=$(qr "$ADMIN" "INSERT INTO public.companies (slug, name_ar, name_en, created_by, institution_id) VALUES ('q-admco','q','Q','$ADMIN','$QI2') RETURNING institution_id;")
check "authenticated company insert with institution_id=inst2 stores the default" "$out" "$QDEF"
# approve_access_request is service-only and its invitation guard refuses
# role=authenticated, so the path is checked in two halves: (1) the real RPC as
# the server calls it puts the company in the default institution; (2) a
# SECURITY DEFINER function (like approve_access_request) called with
# role=authenticated and an explicit inst2 still gets the default, because the
# guard reads current_setting('role'), not current_user (the owner).
Q_REQ=$(q service "INSERT INTO public.access_requests (email, full_name, join_method, new_company_name_ar, new_company_name_en) VALUES ('qaar@test.local','Q','new_company','ق','QAar') RETURNING id;")
q service "SELECT * FROM public.approve_access_request('$Q_REQ','$ADMIN',NULL,'tech','q-aarco');" >/dev/null
su_eq "approve_access_request creates the company in the default institution" "$QDEF" "SELECT institution_id FROM public.companies WHERE slug='q-aarco';"
Q_AAR=$(sur "\\o /dev/null
CREATE FUNCTION public.zz_q_definer_company(_inst uuid) RETURNS uuid LANGUAGE sql SECURITY DEFINER SET search_path = public AS \$f\$ INSERT INTO public.companies (slug, name_ar, name_en, created_by, institution_id) VALUES ('q-defco','q','Q','$ADMIN',_inst) RETURNING institution_id \$f\$;
GRANT EXECUTE ON FUNCTION public.zz_q_definer_company(uuid) TO authenticated;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims','{\"sub\":\"$ADMIN\",\"role\":\"authenticated\"}',true);
\\o
SELECT public.zz_q_definer_company('$QI2');")
check "SECURITY DEFINER path with role=authenticated gets the default institution" "$Q_AAR" "$QDEF"
expect_err "authenticated cannot UPDATE brands.shariah_required" "$OWNER" "permission denied" \
  "UPDATE public.brands SET shariah_required=false WHERE symbol='TSTC';"
su_eq "brands.shariah_required unchanged" "t" "SELECT shariah_required FROM public.brands WHERE symbol='TSTC';"

section "Q3 shariah_gate matrix (mode x required x ruling) and fallbacks"
# Four unpublished brands in inst2, one per ruling: none, halal, non_halal, reviewing.
su "INSERT INTO public.brands (symbol, slug, name_ar, name_en, reference_price, published, company_id) VALUES
  ('QGN','qgn','n','QGN',10,false,'$QCO2'), ('QGH','qgh','h','QGH',10,false,'$QCO2'),
  ('QGX','qgx','x','QGX',10,false,'$QCO2'), ('QGR','qgr','r','QGR',10,false,'$QCO2') ON CONFLICT DO NOTHING;" >/dev/null
q "$BOARD" "INSERT INTO public.shariah_decisions (symbol, status, reason) VALUES ('QGH','halal','q');" >/dev/null
q "$BOARD" "INSERT INTO public.shariah_decisions (symbol, status, reason) VALUES ('QGX','non_halal','q');" >/dev/null
q "$BOARD" "INSERT INTO public.shariah_decisions (symbol, status, reason) VALUES ('QGR','reviewing','q');" >/dev/null
su_eq "matrix rulings in place" "QGH:halal|QGN:|QGR:reviewing|QGX:non_halal" \
  "SELECT string_agg(s || ':' || coalesce(public.current_shariah_status(s), ''), '|' ORDER BY s) FROM unnest(ARRAY['QGN','QGH','QGX','QGR']) s;"
for mode in mandatory optional disabled; do
  qset "$QI2" "$mode"
  for req in true false; do
    su "UPDATE public.brands SET shariah_required=$req WHERE symbol IN ('QGN','QGH','QGX','QGR');" >/dev/null
    for pair in QGN:required_missing QGH:compliant QGX:non_compliant QGR:reviewing; do
      sym=${pair%%:*}; exp=${pair#*:}
      if [ "$mode" = disabled ] || { [ "$mode" = optional ] && [ "$req" = false ]; }; then exp=not_applicable; fi
      expect_eq "gate mode=$mode required=$req $sym -> $exp" service "$exp|$exp" \
        "SELECT public.shariah_gate(id) || '|' || public.shariah_gate_symbol(symbol) FROM public.brands WHERE symbol='$sym';"
    done
  done
done
su "UPDATE public.brands SET shariah_required=true WHERE symbol IN ('QGN','QGH','QGX','QGR');" >/dev/null
qset "$QI2" mandatory
expect_eq "unknown brand id falls back to mandatory (required_missing)" service "required_missing|false" \
  "SELECT public.shariah_gate(gen_random_uuid()) || '|' || public.shariah_buy_blocked(gen_random_uuid());"
expect_eq "symbol with no brand falls back to mandatory, never NULL" service "required_missing|false" \
  "SELECT public.shariah_gate_symbol('QNOBRAND') || '|' || public.shariah_buy_blocked_symbol('QNOBRAND');"
expect_eq "NULL brand id is never NULL" service "required_missing" "SELECT public.shariah_gate(NULL);"
out=$(qr service "DELETE FROM public.institution_shariah_settings WHERE institution_id='$QI2';
SELECT public.shariah_gate_symbol('QGN') || '|' || public.shariah_gate_symbol('QGX') || '|' || public.shariah_buy_blocked_symbol('QGX');")
check "missing settings row falls back to mandatory" "$(tail -1 <<<"$out")" "required_missing|non_compliant|true"
expect_eq "buy block: non_compliant + block_buys blocks; halal and reviewing do not" service "true|false|false|false" \
  "SELECT string_agg(public.shariah_buy_blocked_symbol(s)::text, '|' ORDER BY o) FROM unnest(ARRAY['QGX','QGH','QGR','QGN']) WITH ORDINALITY u(s, o);"
qset "$QI2" mandatory none
expect_eq "trading_effect=none never blocks buys" service "f" "SELECT public.shariah_buy_blocked_symbol('QGX');"
qset "$QI2" mandatory

section "Q4 couplings under mandatory, disabled and optional"
# QGX: non_halal, published for trading inside rolled-back transactions only.
QBUY="UPDATE public.brands SET published=true WHERE symbol='QGX';
SET LOCAL ROLE service_role;
SELECT status FROM public.match_order('$DAVE','QGX','brand','buy','limit',1,10);"
for mode in mandatory disabled optional; do
  qset "$QI2" "$mode"
  out=$(sur "$QBUY")
  if [ "$mode" = disabled ]; then
    if grep -q SHARIAH_BLOCKED <<<"$out"; then bad "match_order: mode=disabled does not Shariah-block buys" "$out"; else ok "match_order: mode=disabled does not Shariah-block buys"; fi
  else
    if grep -q SHARIAH_BLOCKED <<<"$out"; then ok "match_order: mode=$mode (required=true) blocks buys on a non_halal brand"; else bad "match_order: mode=$mode (required=true) blocks buys on a non_halal brand" "$out"; fi
  fi
done
# optional: required=true blocks, required=false does not.
qset "$QI2" optional
su "UPDATE public.brands SET shariah_required=false WHERE symbol='QGX';" >/dev/null
out=$(sur "$QBUY")
if grep -q SHARIAH_BLOCKED <<<"$out"; then bad "match_order: optional + required=false does not block" "$out"; else ok "match_order: optional + required=false does not block"; fi
su "UPDATE public.brands SET shariah_required=true WHERE symbol='QGX';" >/dev/null
qset "$QI2" mandatory
out=$(sur "UPDATE public.brands SET published=true WHERE symbol='QGX'; SET LOCAL ROLE service_role; SELECT * FROM public.match_order('$BOB','QGX','brand','sell','limit',1,10);")
if grep -q SHARIAH_BLOCKED <<<"$out"; then bad "match_order: sells are never Shariah-blocked" "$out"; else ok "match_order: sells are never Shariah-blocked"; fi

# set_instrument_published on QGN (no ruling).
QPUB="SET LOCAL ROLE service_role; SELECT symbol || '|' || published FROM public.set_instrument_published('QGN', true, '$ADMIN');"
qset "$QI2" mandatory
out=$(sur "$QPUB")
if grep -q SHARIAH_RULING_REQUIRED <<<"$out"; then ok "set_instrument_published: mandatory needs a ruling"; else bad "set_instrument_published: mandatory needs a ruling" "$out"; fi
qset "$QI2" disabled
out=$(sur "$QPUB")
if grep -q "QGN|t" <<<"$out"; then ok "set_instrument_published: disabled lists without a ruling"; else bad "set_instrument_published: disabled lists without a ruling" "$out"; fi
qset "$QI2" optional
out=$(sur "$QPUB")
if grep -q SHARIAH_RULING_REQUIRED <<<"$out"; then ok "set_instrument_published: optional + required=true needs a ruling"; else bad "set_instrument_published: optional + required=true needs a ruling" "$out"; fi
out=$(sur "UPDATE public.brands SET shariah_required=false WHERE symbol='QGN'; $QPUB")
if grep -q "QGN|t" <<<"$out"; then ok "set_instrument_published: optional + required=false lists without a ruling"; else bad "set_instrument_published: optional + required=false lists without a ruling" "$out"; fi
su_eq "QGN still unpublished after rolled-back listings" "f" "SELECT published FROM public.brands WHERE symbol='QGN';"

# shariah_decisions_enforce: a non_halal ruling cancels open buys only when blocking applies.
QENF() {
  sur "\\o /dev/null
UPDATE public.brands SET published=true WHERE symbol='QGH';
SET LOCAL ROLE service_role;
SELECT * FROM public.match_order('$DAVE','QGH','brand','buy','limit',1,9);
RESET ROLE;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims','{\"sub\":\"$BOARD\",\"role\":\"authenticated\"}',true);
INSERT INTO public.shariah_decisions (symbol, status, reason, change_reason) VALUES ('QGH','non_halal','q','q');
RESET ROLE;
\\o
SELECT string_agg(status, ',') FROM public.orders WHERE symbol='QGH' AND user_id='$DAVE' AND side='buy';"
}
qset "$QI2" mandatory
out=$(QENF)
if [ "$out" = cancelled ]; then ok "shariah_decisions_enforce: mandatory cancels open buys on non_halal"; else bad "shariah_decisions_enforce: mandatory cancels open buys on non_halal" "$out"; fi
qset "$QI2" disabled
out=$(QENF)
if [ "$out" = open ]; then ok "shariah_decisions_enforce: disabled keeps open buys"; else bad "shariah_decisions_enforce: disabled keeps open buys" "$out"; fi
qset "$QI2" optional
out=$(QENF)
if [ "$out" = cancelled ]; then ok "shariah_decisions_enforce: optional + required=true cancels"; else bad "shariah_decisions_enforce: optional + required=true cancels" "$out"; fi
qset "$QI2" mandatory

section "Q5 parity with pre-Phase-2 behavior"
su_eq "default institution still mandatory/block_buys" "mandatory|block_buys" \
  "SELECT mode || '|' || trading_effect FROM public.institution_shariah_settings WHERE institution_id='$QDEF';"
su_eq "default institution: gate matches the legacy ruling check for every brand" "0" \
  "SELECT count(*) FROM public.brands b JOIN public.companies c ON c.id=b.company_id WHERE c.institution_id='$QDEF' AND ((public.shariah_gate(b.id)='required_missing') <> (public.current_shariah_status(b.symbol) IS NULL) OR public.shariah_buy_blocked(b.id) <> coalesce(public.current_shariah_status(b.symbol)='non_halal', false));"
su_eq "brands without a company: gate matches the legacy ruling check" "0" \
  "SELECT count(*) FROM public.brands b WHERE b.company_id IS NULL AND ((public.shariah_gate(b.id)='required_missing') <> (public.current_shariah_status(b.symbol) IS NULL) OR public.shariah_buy_blocked(b.id) <> coalesce(public.current_shariah_status(b.symbol)='non_halal', false));"
su_eq "approve_listing has exactly one overload" "1" \
  "SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname='approve_listing';"
su_eq "couplings call the gate" "4" \
  "SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname IN ('set_instrument_published','approve_listing','match_order','shariah_decisions_enforce') AND p.prosrc ~ 'shariah_(gate|buy_blocked)';"
su_eq "anon cannot execute any coupling" "0" \
  "SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname IN ('set_instrument_published','approve_listing','match_order','shariah_decisions_enforce') AND has_function_privilege('anon', p.oid, 'EXECUTE');"

# Restore: inst2 back to mandatory/block_buys, default untouched, flags true.
qset "$QI2" mandatory
su "UPDATE public.brands SET shariah_required=true WHERE symbol LIKE 'QG_';" >/dev/null
su_eq "settings restored" "mandatory|block_buys|mandatory|block_buys" \
  "SELECT string_agg(mode || '|' || trading_effect, '|' ORDER BY institution_id) FROM public.institution_shariah_settings WHERE institution_id IN ('$QDEF','$QI2');"
