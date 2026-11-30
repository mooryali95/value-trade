# shellcheck shell=bash
# Phase 2 slice 2: institution scoping, Shariah gate readers and the
# optional-mode write path (20261101090000, 090050, 090100, 090200).
# Sourced by supabase/tests/security.sh after both re-apply loops.
#
#   (a) isolation: members of A cannot see B's brands, companies, orders,
#       trades, positions; platform_admin keeps the global view
#   (b) membership backfill + trg_auth_user_default_institution
#   (c) gate parity under mandatory (readiness == ruling 'halal')
#   (d) audited admin RPCs: audit row in the same transaction, atomicity
#   (e) privilege audit: public_shariah_gates / helpers not granted to anon,
#       the 20261015090000 lockdown list still exists and stays anon-locked
#   (f) shariah_required guard per mode (optional / mandatory / disabled)
#   (g) approve_listing carries the submission's choice onto the brand
#
# RE-APPLY HAZARD: 20261020090100's self-check raises when any brands or
# product_submissions row has shariah_required=false. Every test that writes
# false runs inside BEGIN ... ROLLBACK (rb below), and the last check asserts
# that no false row is left behind.

# rb <sql>: run as the migration owner in one transaction that is rolled back.
# Only output after a "\o" line in <sql> is printed.
rb() { printf 'BEGIN;\n\\o /dev/null\n%s\nROLLBACK;\n' "$1" | "${PSQL[@]}" 2>&1 | grep -v '^ROLLBACK$'; }
# as <uuid>: SQL prefix switching to an authenticated user inside rb.
as() { printf "SET LOCAL ROLE authenticated; SELECT set_config('request.jwt.claims','{\"sub\":\"%s\",\"role\":\"authenticated\"}',true);" "$1"; }
AS_SVC="SET LOCAL ROLE service_role; SELECT set_config('request.jwt.claims','{\"role\":\"service_role\"}',true);"
SDEF=00000000-0000-0000-0000-000000000001

section "S (a) cross-institution isolation"
XIA=$(su "INSERT INTO public.institutions (slug, name_ar, name_en) VALUES ('x-inst-a','س أ','X Inst A') RETURNING id;" | head -1)
XIB=$(su "INSERT INTO public.institutions (slug, name_ar, name_en) VALUES ('x-inst-b','س ب','X Inst B') RETURNING id;" | head -1)
su "INSERT INTO public.institution_shariah_settings (institution_id, mode) VALUES ('$XIA','mandatory'),('$XIB','mandatory') ON CONFLICT (institution_id) DO NOTHING;" >/dev/null
XUA=$(newuser x_usera@test.local); XUB=$(newuser x_userb@test.local)
su "DELETE FROM public.institution_members WHERE user_id IN ('$XUA','$XUB');
    INSERT INTO public.institution_members (institution_id, user_id, role) VALUES ('$XIA','$XUA','member'),('$XIB','$XUB','member');" >/dev/null
XCA=$(su "INSERT INTO public.companies (slug, name_ar, name_en, created_by, institution_id) VALUES ('x-co-a','أ','X Co A','$XUA','$XIA') RETURNING id;" | head -1)
XCB=$(su "INSERT INTO public.companies (slug, name_ar, name_en, created_by, institution_id) VALUES ('x-co-b','ب','X Co B','$XUB','$XIB') RETURNING id;" | head -1)
su "INSERT INTO public.company_members (company_id, user_id, role) VALUES ('$XCA','$XUA','owner'),('$XCB','$XUB','owner') ON CONFLICT DO NOTHING;
    INSERT INTO public.brands (symbol, slug, name_ar, name_en, reference_price, published, company_id) VALUES ('XISA','xisa','a','X A',10,true,'$XCA'),('XISB','xisb','b','X B',10,true,'$XCB');
    INSERT INTO public.orders (user_id, symbol, side, type, qty, price, status) VALUES ('$XUB','XISB','sell','limit',1,10,'open');
    INSERT INTO public.trades (symbol, qty, price, buyer_id, seller_id) VALUES ('XISB',1,10,'$XUB','$XUB');
    INSERT INTO public.positions (user_id, symbol, qty) VALUES ('$XUB','XISB',5) ON CONFLICT DO NOTHING;" >/dev/null
XCNT="SELECT (SELECT count(*) FROM public.brands WHERE symbol='XISB') || '|' || (SELECT count(*) FROM public.companies WHERE id='$XCB') || '|' || (SELECT count(*) FROM public.orders WHERE symbol='XISB') || '|' || (SELECT count(*) FROM public.trades WHERE symbol='XISB') || '|' || (SELECT count(*) FROM public.positions WHERE symbol='XISB');"
expect_eq "A sees none of B's brand/company/orders/trades/positions" "$XUA" "0|0|0|0|0" "$XCNT"
expect_eq "B sees its own brand/company/order/trade/position" "$XUB" "1|1|1|1|1" "$XCNT"
expect_eq "A's public_shariah_gates and market overview omit B" "$XUA" "0|0" \
  "SELECT (SELECT count(*) FROM public.public_shariah_gates() WHERE symbol='XISB') || '|' || (SELECT count(*) FROM public.public_market_overview() o WHERE o.symbol='XISB');"
expect_eq "platform_admin sees both brands and companies" "$ADMIN" "2|2" \
  "SELECT (SELECT count(*) FROM public.brands WHERE symbol IN ('XISA','XISB')) || '|' || (SELECT count(*) FROM public.companies WHERE id IN ('$XCA','$XCB'));"
su "DELETE FROM public.trades WHERE symbol='XISB'; DELETE FROM public.orders WHERE symbol='XISB'; DELETE FROM public.positions WHERE symbol='XISB';" >/dev/null

section "S (b) membership backfill and signup trigger"
su_eq "every auth user belongs to an institution" "0" \
  "SELECT count(*) FROM auth.users u WHERE NOT EXISTS (SELECT 1 FROM public.institution_members m WHERE m.user_id = u.id);"
XNEW=$(newuser x_newcomer@test.local)
su_eq "a new user joins the default institution" "1" \
  "SELECT count(*) FROM public.institution_members WHERE user_id='$XNEW' AND institution_id='$SDEF';"
su_eq "trigger present on auth.users" "1" \
  "SELECT count(*) FROM pg_trigger WHERE tgname='trg_auth_user_default_institution' AND tgrelid='auth.users'::regclass AND NOT tgisinternal;"

section "S (c) gate parity under mandatory"
su_eq "gate readiness equals the 'halal' ruling for every mandatory required brand" "0" \
  "SELECT count(*) FROM public.brands b
     LEFT JOIN public.companies c ON c.id = b.company_id
     LEFT JOIN public.institution_shariah_settings s ON s.institution_id = COALESCE(c.institution_id, '$SDEF')
    WHERE COALESCE(s.mode,'mandatory')='mandatory' AND b.shariah_required
      AND (public.shariah_gate(b.id) IN ('compliant','not_applicable')) IS DISTINCT FROM COALESCE(public.current_shariah_status(b.symbol) = 'halal', false);"
su_eq "public_shariah_gates matches shariah_gate per brand" "0" \
  "SELECT count(*) FROM public.public_shariah_gates() g WHERE g.shariah_gate IS DISTINCT FROM public.shariah_gate(g.brand_id);"
su_eq "public_shariah_gates lists published brands only" "0" \
  "SELECT count(*) FROM public.public_shariah_gates() g JOIN public.brands b ON b.id = g.brand_id WHERE NOT b.published;"
su_eq "integrity_report runs" "t" "SELECT (SELECT count(*) FROM public.integrity_report()) >= 0;"

section "S (d) audited admin RPCs, atomicity"
su "UPDATE public.institution_members SET role='admin' WHERE user_id='$XUA' AND institution_id='$XIA';" >/dev/null
check "settings change and audit row commit together" \
  "$(rb "$AS_SVC
SELECT r->>'changed' AS ch FROM public.admin_update_institution_shariah_settings('$XIA','$XUA','optional',false,6,'none') r \gset
RESET ROLE;
\o
SELECT :'ch' || '|' || (SELECT mode FROM public.institution_shariah_settings WHERE institution_id='$XIA') || '|' || (SELECT count(*) FROM public.audit_log WHERE action='institution.shariah_settings_update' AND entity_id='$XIA' AND created_at = now());")" \
  "true|optional|1"
A0=$(su "SELECT count(*) FROM public.audit_log WHERE entity_id='$XIA';" | head -1)
expect_err "an invalid trading effect fails" service "INVALID_TRADING_EFFECT" \
  "SELECT public.admin_update_institution_shariah_settings('$XIA','$XUA','optional',false,6,'sell_only');"
expect_err "admin of A cannot edit B" service "FORBIDDEN" "SELECT public.admin_update_institution('$XIB','$XUA','x','y');"
su_eq "failed calls changed nothing and wrote no audit row" "mandatory|X Inst B|$A0" \
  "SELECT (SELECT mode FROM public.institution_shariah_settings WHERE institution_id='$XIA') || '|' || (SELECT name_en FROM public.institutions WHERE id='$XIB') || '|' || (SELECT count(*) FROM public.audit_log WHERE entity_id='$XIA');"

section "S (e) privilege audit"
for fn in "public.public_shariah_gates()" "public.my_institution_ids()" "public.can_see_institution(uuid)" "public.brand_institution_id(uuid)" "public.symbol_institution_id(text)"; do
  su_eq "anon has no EXECUTE on $fn" "f" "SELECT has_function_privilege('anon','$fn','EXECUTE');"
done
su_eq "public_shariah_gates: authenticated+service_role, definer, pinned search_path, owner postgres" "true|true|true|true|postgres" \
  "SELECT has_function_privilege('authenticated','public.public_shariah_gates()','EXECUTE') || '|' || has_function_privilege('service_role','public.public_shariah_gates()','EXECUTE') || '|' || p.prosecdef || '|' || (p.proconfig::text LIKE '%search_path=public%') || '|' || pg_get_userbyid(p.proowner) FROM pg_proc p WHERE p.oid='public.public_shariah_gates()'::regprocedure;"
su_eq "shariah_gate grants not widened" "false|false|false|false" \
  "SELECT has_function_privilege('anon','public.shariah_gate(uuid)','EXECUTE') || '|' || has_function_privilege('authenticated','public.shariah_gate(uuid)','EXECUTE') || '|' || has_function_privilege('anon','public.shariah_gate_symbol(text)','EXECUTE') || '|' || has_function_privilege('authenticated','public.shariah_gate_symbol(text)','EXECUTE');"
LOCK_SIGS="public.public_market_overview(uuid) public.public_market_summary() public.public_instrument(text) public.public_candles(text,text,integer) public.public_recent_trades(text,integer) public.public_shariah_rulings() public.public_company_profile(uuid) public.get_order_book(text,integer)"
for sig in $LOCK_SIGS; do
  su_eq "20261015090000 lockdown: $sig exists, anon locked, authenticated allowed" "true|false|true" \
    "SELECT (to_regprocedure('$sig') IS NOT NULL) || '|' || has_function_privilege('anon','$sig','EXECUTE') || '|' || has_function_privilege('authenticated','$sig','EXECUTE');"
done
su_eq "no public_* overloads beyond the lockdown list and public_shariah_gates" "0" \
  "SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname LIKE 'public\_%'
     AND p.oid::regprocedure::text NOT IN ('public_market_overview(uuid)','public_market_summary()','public_instrument(text)','public_candles(text,text,integer)','public_recent_trades(text,integer)','public_shariah_rulings()','public_company_profile(uuid)','public_shariah_gates()');"
su_eq "no public_* function executable by anon" "0" \
  "SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname LIKE 'public\_%' AND has_function_privilege('anon', p.oid, 'EXECUTE');"

section "S (f) shariah_required guard by institution mode (rolled back)"
# guard <mode> <client value> -> stored shariah_required for an authenticated insert
guard() {
  rb "UPDATE public.institution_shariah_settings SET mode='$1' WHERE institution_id='$XIA';
$(as "$XUA")
INSERT INTO public.product_submissions (company_id, submitted_by, asset_class, symbol, name_ar, name_en, shariah_required)
  VALUES ('$XCA', auth.uid(), 'brand', 'XGRD', 'x', 'x', $2) RETURNING shariah_required AS r \gset
RESET ROLE;
\o
SELECT :'r';"
}
check "optional: false persists false" "$(guard optional false)" "f"
check "optional: true persists true" "$(guard optional true)" "t"
check "mandatory: false forced to true" "$(guard mandatory false)" "t"
check "disabled: false forced to true" "$(guard disabled false)" "t"
check "disabled: gate is still not_applicable for a required brand" \
  "$(rb "UPDATE public.institution_shariah_settings SET mode='disabled' WHERE institution_id='$XIA';
\o
SELECT b.shariah_required || '|' || public.shariah_gate(b.id) FROM public.brands b WHERE b.symbol='XISA';")" \
  "true|not_applicable"
check "service_role writes are not rewritten by the guard (mandatory)" \
  "$(rb "$AS_SVC
INSERT INTO public.product_submissions (company_id, submitted_by, asset_class, symbol, name_ar, name_en)
  VALUES ('$XCA', '$XUA', 'brand', 'XSVC', 'x', 'x') RETURNING shariah_required AS r \gset
RESET ROLE;
\o
SELECT :'r';")" "t"

section "S (g) approve_listing carries the choice onto the brand (rolled back)"
XREV=$(newuser x_reviewer@test.local)
su "INSERT INTO public.user_roles (user_id, role) VALUES ('$XREV','shariah_board') ON CONFLICT DO NOTHING;" >/dev/null
# listed <mode> <client value> <symbol> -> "brands.shariah_required|gate|status"
listed() {
  rb "UPDATE public.institution_shariah_settings SET mode='$1' WHERE institution_id='$XIA';
$(as "$XUA")
INSERT INTO public.product_submissions (company_id, submitted_by, asset_class, symbol, name_ar, name_en, sector, shariah_required)
  VALUES ('$XCA', auth.uid(), 'brand', '$3', 'x', 'Product $3', 'Retail', $2) RETURNING id AS sid \gset
RESET ROLE;
$AS_SVC
SELECT * FROM public.review_submission(:'sid', '$XREV', 'approved', 'Compliant activity');
SELECT * FROM public.approve_listing(:'sid', '$ADMIN', 10);
RESET ROLE;
\o
SELECT b.shariah_required || '|' || public.shariah_gate(b.id) || '|' || s.status FROM public.product_submissions s JOIN public.brands b ON b.source_submission_id = s.id WHERE s.id = :'sid';"
}
check "optional(false): brand not required, gate not_applicable, listed" "$(listed optional false XGOPT)" "false|not_applicable|listed"
check "optional(true): brand required, gate compliant, listed" "$(listed optional true XGOPR)" "true|compliant|listed"
check "disabled: gate not_applicable from the mode, listed" "$(listed disabled false XGDIS)" "true|not_applicable|listed"
check "mandatory: unchanged outcome (required, compliant, listed)" "$(listed mandatory false XGMAN)" "true|compliant|listed"

section "S cleanup"
su "DELETE FROM public.brands WHERE symbol IN ('XISA','XISB');" >/dev/null
su_eq "no shariah_required=false rows remain (20261020090100 stays re-appliable)" "0|0" \
  "SELECT (SELECT count(*) FROM public.brands WHERE shariah_required IS NOT TRUE) || '|' || (SELECT count(*) FROM public.product_submissions WHERE shariah_required IS NOT TRUE);"
