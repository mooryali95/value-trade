# shellcheck shell=bash
# Phase 2 slice 2: cross-institution isolation + institution admin RPC
# (20261101090100, 20261101090200). Sourced by supabase/tests/security.sh.
#
#   S1  two institutions: a member of A cannot see B's brands, companies,
#       orders, trades, positions or B's instruments via the public_* RPCs;
#       platform_admin keeps the global view
#   S2  admin_update_institution_settings: service_role only, actor check,
#       validation, audit row in the same transaction, anon/authenticated none

for mig in shariah_gate_readers shariah_required_write_path institution_scoped_reads institution_admin_rpcs; do
  f=$(ls "$REPO"/supabase/migrations/*_"$mig".sql 2>/dev/null | head -1)
  if [ -n "$f" ] && out=$("${PSQL[@]}" -1 -f "$f" 2>&1 >/dev/null); then ok "re-apply $mig"
  else bad "re-apply $mig" "${f:-$mig not found} ${out:-}"; fi
done

SDEF=00000000-0000-0000-0000-000000000001
section "S1 cross-institution isolation"
SIA=$(su "INSERT INTO public.institutions (slug, name_ar, name_en) VALUES ('s-inst-a','أ','Inst A') ON CONFLICT (slug) DO UPDATE SET name_en=EXCLUDED.name_en RETURNING id;" | head -1)
SIB=$(su "INSERT INTO public.institutions (slug, name_ar, name_en) VALUES ('s-inst-b','ب','Inst B') ON CONFLICT (slug) DO UPDATE SET name_en=EXCLUDED.name_en RETURNING id;" | head -1)
for i in "$SIA" "$SIB"; do
  su "INSERT INTO public.institution_shariah_settings (institution_id, mode) VALUES ('$i','mandatory') ON CONFLICT (institution_id) DO NOTHING;" >/dev/null
done
SUA=$(newuser s_usera@test.local); SUB=$(newuser s_userb@test.local)
# Only A / only B (drop the default membership the signup trigger adds).
su "DELETE FROM public.institution_members WHERE user_id IN ('$SUA','$SUB');" >/dev/null
su "INSERT INTO public.institution_members (institution_id, user_id, role) VALUES ('$SIA','$SUA','member'),('$SIB','$SUB','member');" >/dev/null
SCA=$(q service "INSERT INTO public.companies (slug, name_ar, name_en, created_by, institution_id) VALUES ('s-co-a','أ','S Co A','$SUA','$SIA') RETURNING id;")
SCB=$(q service "INSERT INTO public.companies (slug, name_ar, name_en, created_by, institution_id) VALUES ('s-co-b','ب','S Co B','$SUB','$SIB') RETURNING id;")
su "INSERT INTO public.company_members (company_id, user_id, role) VALUES ('$SCA','$SUA','viewer'),('$SCB','$SUB','viewer') ON CONFLICT DO NOTHING;" >/dev/null
su "INSERT INTO public.brands (symbol, slug, name_ar, name_en, reference_price, published, company_id) VALUES ('SISA','sisa','a','S Inst A',10,true,'$SCA'),('SISB','sisb','b','S Inst B',10,true,'$SCB');" >/dev/null
su "INSERT INTO public.orders (user_id, symbol, side, type, qty, price, status) VALUES ('$SUB','SISB','sell','limit',1,10,'open');" >/dev/null
su "INSERT INTO public.trades (symbol, qty, price, buyer_id, seller_id) VALUES ('SISB',1,10,'$SUB','$SUB');" >/dev/null
su "INSERT INTO public.positions (user_id, symbol, qty) VALUES ('$SUB','SISB',5) ON CONFLICT DO NOTHING;" >/dev/null
su_eq "fixtures: B owns one order, trade and position on SISB" "1|1|1" \
  "SELECT (SELECT count(*) FROM public.orders WHERE symbol='SISB') || '|' || (SELECT count(*) FROM public.trades WHERE symbol='SISB') || '|' || (SELECT count(*) FROM public.positions WHERE symbol='SISB');"

expect_eq "A sees A's brand, not B's" "$SUA" "SISA" "SELECT string_agg(symbol, ',' ORDER BY symbol) FROM public.brands WHERE symbol IN ('SISA','SISB');"
expect_eq "B sees B's brand, not A's" "$SUB" "SISB" "SELECT string_agg(symbol, ',' ORDER BY symbol) FROM public.brands WHERE symbol IN ('SISA','SISB');"
expect_eq "A cannot see B's company" "$SUA" "0" "SELECT count(*) FROM public.companies WHERE id='$SCB';"
expect_eq "A cannot see B's orders, trades or positions" "$SUA" "0|0|0" \
  "SELECT (SELECT count(*) FROM public.orders WHERE symbol='SISB') || '|' || (SELECT count(*) FROM public.trades WHERE symbol='SISB') || '|' || (SELECT count(*) FROM public.positions WHERE symbol='SISB');"
expect_eq "B sees its own order, trade and position" "$SUB" "1|1|1" \
  "SELECT (SELECT count(*) FROM public.orders WHERE symbol='SISB') || '|' || (SELECT count(*) FROM public.trades WHERE symbol='SISB') || '|' || (SELECT count(*) FROM public.positions WHERE symbol='SISB');"
expect_eq "public_market_overview for A omits B's instrument" "$SUA" "0" "SELECT count(*) FROM public.public_market_overview() o WHERE o.symbol='SISB';"
expect_eq "public_instrument('sisb') is empty for A" "$SUA" "0" "SELECT count(*) FROM public.public_instrument('sisb');"
expect_eq "public_company_profile(B) is empty for A" "$SUA" "0" "SELECT count(*) FROM public.public_company_profile('$SCB');"
expect_eq "public_shariah_gates for A omits B" "$SUA" "0" "SELECT count(*) FROM public.public_shariah_gates() WHERE symbol='SISB';"
expect_eq "public_market_overview for B includes B's instrument" "$SUB" "1" "SELECT count(*) FROM public.public_market_overview() o WHERE o.symbol='SISB';"
expect_eq "platform_admin sees both instruments" "$ADMIN" "2" "SELECT count(*) FROM public.brands WHERE symbol IN ('SISA','SISB');"
expect_eq "default-institution user does not see A or B instruments" "$VIEWER" "0" "SELECT count(*) FROM public.brands WHERE symbol IN ('SISA','SISB');"
# The fixtures above bypass issuance; remove them so the later unit-ledger
# integrity checks only see real flows.
su "DELETE FROM public.trades WHERE symbol='SISB'; DELETE FROM public.orders WHERE symbol='SISB'; DELETE FROM public.positions WHERE symbol='SISB';" >/dev/null

section "S2 admin_update_institution_settings"
SFN="public.admin_update_institution_settings(uuid,uuid,text,text,text,boolean,integer,text)"
su_eq "service_role only (anon no, authenticated no, service yes)" "false|false|true" \
  "SELECT has_function_privilege('anon','$SFN','EXECUTE') || '|' || has_function_privilege('authenticated','$SFN','EXECUTE') || '|' || has_function_privilege('service_role','$SFN','EXECUTE');"
expect_err "authenticated cannot call it" "$ADMIN" "permission denied" "SELECT public.admin_update_institution_settings('$SIA','$ADMIN','a','A','optional',false,6,'none');"
expect_err "anon cannot call it" anon "permission denied" "SELECT public.admin_update_institution_settings('$SIA','$ADMIN','a','A','optional',false,6,'none');"
expect_err "a plain member is FORBIDDEN" service "FORBIDDEN" "SELECT public.admin_update_institution_settings('$SIA','$SUA','a','A','optional',false,6,'none');"
expect_err "an admin of B cannot edit A" service "FORBIDDEN" \
  "UPDATE public.institution_members SET role='admin' WHERE user_id='$SUB' AND institution_id='$SIB'; SELECT public.admin_update_institution_settings('$SIA','$SUB','a','A','optional',false,6,'none');"
expect_err "invalid mode" service "INVALID_MODE" "SELECT public.admin_update_institution_settings('$SIA','$ADMIN','a','A','sometimes',false,6,'none');"
expect_err "invalid interval" service "INVALID_INTERVAL" "SELECT public.admin_update_institution_settings('$SIA','$ADMIN','a','A','optional',false,0,'none');"
expect_err "invalid trading effect" service "INVALID_TRADING_EFFECT" "SELECT public.admin_update_institution_settings('$SIA','$ADMIN','a','A','optional',false,6,'sell_only');"
expect_err "blank name" service "INVALID_NAME" "SELECT public.admin_update_institution_settings('$SIA','$ADMIN',' ','A','optional',false,6,'none');"
expect_err "unknown institution" service "INSTITUTION_NOT_FOUND" "SELECT public.admin_update_institution_settings(gen_random_uuid(),'$ADMIN','a','A','optional',false,6,'none');"
expect_err "all-null call raises" service "" "SELECT public.admin_update_institution_settings(NULL,NULL,NULL,NULL,NULL,NULL,NULL,NULL);"
su_eq "all-null call writes no audit row" "0" "SELECT count(*) FROM public.audit_log WHERE action='institution.settings_update';"
su "UPDATE public.institution_members SET role='admin' WHERE user_id='$SUA' AND institution_id='$SIA';" >/dev/null
expect_eq "institution admin updates names + settings" service "optional|f|6|none|A2" \
  "SELECT r->>'mode' || '|' || (CASE WHEN (r->>'default_required')::boolean THEN 't' ELSE 'f' END) || '|' || (r->>'rescreen_interval_months') || '|' || (r->>'trading_effect') || '|' || (r->>'name_en') FROM public.admin_update_institution_settings('$SIA','$SUA','أ٢','A2','optional',false,6,'none') r;"
su_eq "settings and names stored" "optional|f|6|none|A2|$SUA" \
  "SELECT s.mode || '|' || (CASE WHEN s.default_required THEN 't' ELSE 'f' END) || '|' || s.rescreen_interval_months || '|' || s.trading_effect || '|' || i.name_en || '|' || s.updated_by FROM public.institutions i JOIN public.institution_shariah_settings s ON s.institution_id=i.id WHERE i.id='$SIA';"
su_eq "one audit row with before/after" "1|mandatory|optional" \
  "SELECT count(*) || '|' || max(metadata->'before'->>'mode') || '|' || max(metadata->'after'->>'mode') FROM public.audit_log WHERE action='institution.settings_update' AND entity_id='$SIA';"
expect_ok "platform_admin can edit any institution" service "SELECT public.admin_update_institution_settings('$SIB','$ADMIN','ب','Inst B','mandatory',true,12,'block_buys');"
su_eq "a failed call writes no audit row" "1" "SELECT count(*) FROM public.audit_log WHERE action='institution.settings_update' AND entity_id='$SIA';"
su_eq "default institution untouched (mandatory/block_buys)" "mandatory|block_buys" \
  "SELECT mode || '|' || trading_effect FROM public.institution_shariah_settings WHERE institution_id='$SDEF';"

section "S2b split admin RPCs (090200)"
for fn in "public._actor_can_admin_institution(uuid,uuid)" "public.admin_list_my_institutions(uuid)" "public.admin_get_institution(uuid,uuid)" "public.admin_update_institution(uuid,uuid,text,text)" "public.admin_update_institution_shariah_settings(uuid,uuid,text,boolean,integer,text)" "public.get_my_institution_shariah_policy(uuid)"; do
  su_eq "no anon/authenticated EXECUTE on $fn" "false|false|true" \
    "SELECT has_function_privilege('anon','$fn','EXECUTE') || '|' || has_function_privilege('authenticated','$fn','EXECUTE') || '|' || has_function_privilege('service_role','$fn','EXECUTE');"
done
expect_err "authenticated cannot call admin_get_institution" "$SUA" "permission denied" "SELECT public.admin_get_institution('$SIA','$SUA');"
expect_err "member of A cannot read B" service "FORBIDDEN" "SELECT public.admin_get_institution('$SIB','$SUA');"
expect_eq "A admin reads A" service "A2|optional" "SELECT r->>'name_en' || '|' || (r->>'mode') FROM public.admin_get_institution('$SIA','$SUA') r;"
expect_eq "A admin lists only A" service "1|$SIA" "SELECT jsonb_array_length(r) || '|' || (r->0->>'id') FROM public.admin_list_my_institutions('$SUA') r;"
expect_eq "platform_admin lists all" service "t" "SELECT jsonb_array_length(r) = (SELECT count(*) FROM public.institutions) FROM public.admin_list_my_institutions('$ADMIN') r;"
AUD0=$(su "SELECT count(*) FROM public.audit_log WHERE entity='institution' AND entity_id='$SIA';" | head -1)
expect_eq "no-op name update reports unchanged" service "false" "SELECT r->>'changed' FROM public.admin_update_institution('$SIA','$SUA','أ٢','A2') r;"
expect_eq "no-op settings update reports unchanged" service "false" "SELECT r->>'changed' FROM public.admin_update_institution_shariah_settings('$SIA','$SUA','optional',false,6,'none') r;"
su_eq "no-ops write no audit row" "$AUD0" "SELECT count(*) FROM public.audit_log WHERE entity='institution' AND entity_id='$SIA';"
expect_eq "name update writes" service "true" "SELECT r->>'changed' FROM public.admin_update_institution('$SIA','$SUA','أ٣','A3') r;"
su_eq "name update audited once" "1|A2|A3" "SELECT count(*) || '|' || max(metadata->'before'->>'name_en') || '|' || max(metadata->'after'->>'name_en') FROM public.audit_log WHERE action='institution.update' AND entity_id='$SIA';"
expect_eq "settings update writes" service "true" "SELECT r->>'changed' FROM public.admin_update_institution_shariah_settings('$SIA','$SUA','disabled',true,6,'none') r;"
su_eq "settings update audited once" "1|optional|disabled" "SELECT count(*) || '|' || max(metadata->'before'->>'mode') || '|' || max(metadata->'after'->>'mode') FROM public.audit_log WHERE action='institution.shariah_settings_update' AND entity_id='$SIA';"
expect_err "invalid mode rejected, no write" service "INVALID_MODE" "SELECT public.admin_update_institution_shariah_settings('$SIA','$SUA','x',true,6,'none');"
expect_err "plain member forbidden on names" service "FORBIDDEN" "SELECT public.admin_update_institution('$SIB','$SUA','x','y');"
expect_eq "policy for unaffiliated user is default mandatory" service "mandatory" "SELECT public.get_my_institution_shariah_policy(gen_random_uuid())->>'mode';"
su "UPDATE public.institution_shariah_settings SET mode='optional', default_required=false WHERE institution_id='$SIA';" >/dev/null
