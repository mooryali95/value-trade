# shellcheck shell=bash
# Phase 3: investor profiles, eligibility rules, conflict declarations,
# role_permissions / can() (20261201090000, 090100, 090200, 090300).
# Sourced by supabase/tests/security.sh after both re-apply loops.
#
# Every fixture (institutions, users, memberships, company) is created inside
# BEGIN ... ROLLBACK (rbf below), so nothing is left behind that could break a
# later migration self-check or re-apply. The last check asserts that.

# rb <sql>: one rolled-back transaction as the migration owner; only output
# after a "\o" line is printed.
rb() { printf 'BEGIN;\n\\o /dev/null\n%s\nROLLBACK;\n' "$1" | "${PSQL[@]}" 2>&1 | grep -v '^ROLLBACK$'; }
as() { printf "SET LOCAL ROLE authenticated; SELECT set_config('request.jwt.claims','{\"sub\":\"%s\",\"role\":\"authenticated\"}',true);" "$1"; }
AS_SVC="SET LOCAL ROLE service_role; SELECT set_config('request.jwt.claims','{\"role\":\"service_role\"}',true);"

T3A=7e300000-0000-4000-8000-0000000000a1   # institution A
T3B=7e300000-0000-4000-8000-0000000000b1   # institution B
T3U=7e300000-0000-4000-8000-000000000001   # member of A
T3C=7e300000-0000-4000-8000-000000000002   # compliance_officer of A
T3D=7e300000-0000-4000-8000-000000000003   # admin of A
T3X=7e300000-0000-4000-8000-000000000004   # member of B
T3N=7e300000-0000-4000-8000-0000000000ff   # nobody
T3CA=7e300000-0000-4000-8000-0000000000c1  # company in A
T3CB=7e300000-0000-4000-8000-0000000000c2  # company in B
T3FIX="INSERT INTO public.institutions (id, slug, name_ar, name_en) VALUES ('$T3A','t3-inst-a','أ','T3 A'),('$T3B','t3-inst-b','ب','T3 B');
INSERT INTO auth.users (id, email) VALUES ('$T3U','t3u@test.local'),('$T3C','t3c@test.local'),('$T3D','t3d@test.local'),('$T3X','t3x@test.local');
INSERT INTO public.institution_members (institution_id, user_id, role) VALUES
  ('$T3A','$T3U','member'),('$T3A','$T3C','compliance_officer'),('$T3A','$T3D','admin'),('$T3B','$T3X','member');
INSERT INTO public.companies (id, slug, name_ar, name_en, created_by, institution_id) VALUES
  ('$T3CA','t3-co-a','أ','T3 Co A','$T3D','$T3A'),('$T3CB','t3-co-b','ب','T3 Co B','$T3X','$T3B');"
# rbf <sql>: rb with the fixture loaded first.
rbf() { rb "$T3FIX
$1"; }
# rbf_err <name> <error regex> <sql>
rbf_err() { local out; out=$(rbf "$3"); if grep -qE "ERROR: +.*($2)" <<<"$out"; then ok "$1"; else bad "$1" "expected error /$2/ got: $out"; fi; }
YEAR="now() + interval '1 year'"

section "T (a) anon is denied everywhere"
expect_err "anon cannot read investor_profiles" anon "permission denied" "SELECT count(*) FROM public.investor_profiles;"
expect_err "anon cannot read eligibility_rules" anon "permission denied" "SELECT count(*) FROM public.eligibility_rules;"
expect_err "anon cannot read conflict_declarations" anon "permission denied" "SELECT count(*) FROM public.conflict_declarations;"
expect_err "anon cannot read role_permissions" anon "permission denied" "SELECT count(*) FROM public.role_permissions;"
expect_err "anon cannot EXECUTE can" anon "permission denied for function can" "SELECT public.can('kyc.verify', NULL::uuid);"
expect_err "anon cannot EXECUTE get_my_eligibility" anon "permission denied for function get_my_eligibility" "SELECT public.get_my_eligibility(NULL::uuid);"
expect_err "anon cannot EXECUTE declare_conflict" anon "permission denied for function declare_conflict" "SELECT public.declare_conflict(NULL,NULL,NULL,NULL,NULL);"
expect_err "anon cannot EXECUTE withdraw_conflict" anon "permission denied for function withdraw_conflict" "SELECT public.withdraw_conflict(NULL::uuid);"
su_eq "no anon privilege on the phase 3 tables" "0" \
  "SELECT count(*) FROM information_schema.role_table_grants WHERE table_schema='public' AND grantee IN ('anon','PUBLIC') AND table_name IN ('investor_profiles','eligibility_rules','conflict_declarations','role_permissions');"
su_eq "authenticated has only SELECT on the phase 3 tables" "0" \
  "SELECT count(*) FROM information_schema.role_table_grants WHERE table_schema='public' AND grantee='authenticated' AND privilege_type <> 'SELECT' AND table_name IN ('investor_profiles','eligibility_rules','conflict_declarations','role_permissions');"

section "T (b) seeding triggers and own-profile reads (rolled back)"
check "new institution gets rule v1; new member gets a pending profile" \
  "$(rbf "\o
SELECT (SELECT string_agg(version::text, ',') FROM public.eligibility_rules WHERE institution_id='$T3A') || '|' || (SELECT kyc_status FROM public.investor_profiles WHERE institution_id='$T3A' AND user_id='$T3U') || '|' || (SELECT count(*) FROM public.investor_profiles WHERE institution_id='$T3A');")" \
  "1|pending|3"
check "a member reads only their own profile" \
  "$(rbf "$(as "$T3U")
\o
SELECT (SELECT count(*) FROM public.investor_profiles WHERE user_id = auth.uid() AND institution_id='$T3A') || '|' || (SELECT count(*) FROM public.investor_profiles WHERE user_id <> auth.uid());")" \
  "1|0"
check "a member of B cannot read A's rules or profiles" \
  "$(rbf "$(as "$T3X")
\o
SELECT (SELECT count(*) FROM public.eligibility_rules WHERE institution_id='$T3A') || '|' || (SELECT count(*) FROM public.investor_profiles WHERE institution_id='$T3A');")" \
  "0|0"

section "T (c) can() and get_my_eligibility (rolled back)"
check "can(): own institution true, foreign / nonexistent / NULL false" \
  "$(rbf "$(as "$T3C")
\o
SELECT public.can('kyc.verify','$T3A') || '|' || public.can('kyc.verify','$T3B') || '|' || public.can('kyc.verify','$T3N') || '|' || public.can(NULL,'$T3A') || '|' || public.can('kyc.verify',NULL);")" \
  "true|false|false|false|false"
check "can(): a plain member cannot verify KYC" \
  "$(rbf "$(as "$T3U")
\o
SELECT public.can('kyc.verify','$T3A') || '|' || public.can('eligibility.view_self','$T3A');")" "false|true"
check "get_my_eligibility for a foreign institution: NOT_MEMBER, no caps or version" \
  "$(rbf "$(as "$T3U")
\o
SELECT public.get_my_eligibility('$T3B')::text;")" '{"code": "NOT_MEMBER", "eligible": false}'
check "get_my_eligibility for own institution is not enforced and lists reasons" \
  "$(rbf "$(as "$T3U")
\o
SELECT r->>'code' || '|' || (r->'reasons')::text || '|' || (r->>'enforced') || '|' || (r ? 'caps') FROM public.get_my_eligibility('$T3A') r;")" \
  'NOT_ELIGIBLE|["KYC_PENDING", "CATEGORY_NOT_ALLOWED"]|false|true'

section "T (d) admin RPCs: segregation of duties, generic errors, audit (rolled back)"
E1=$(rbf "$AS_SVC
SELECT public.admin_set_investor_kyc('$T3A','$T3C','$T3X','verified',$YEAR,NULL);" | grep -m1 'ERROR')
E2=$(rbf "$AS_SVC
SELECT public.admin_set_investor_kyc('$T3A','$T3C','$T3N','verified',$YEAR,NULL);" | grep -m1 'ERROR')
if [ -n "$E1" ] && [ "$E1" == "$E2" ] && grep -q TARGET_NOT_FOUND <<<"$E1"; then ok "cross-institution target and missing user get the same generic error"
else bad "cross-institution target and missing user get the same generic error" "[$E1] vs [$E2]"; fi
rbf_err "category RPC: cross-institution target is TARGET_NOT_FOUND" "TARGET_NOT_FOUND" "$AS_SVC
SELECT public.admin_set_investor_category('$T3A','$T3C','$T3X','staff');"
rbf_err "compliance officer of A cannot act on B" "FORBIDDEN" "$AS_SVC
SELECT public.admin_set_investor_kyc('$T3B','$T3C','$T3X','verified',$YEAR,NULL);"
rbf_err "a member cannot verify KYC" "FORBIDDEN" "$AS_SVC
SELECT public.admin_set_investor_kyc('$T3A','$T3U','$T3C','verified',$YEAR,NULL);"
rbf_err "an institution admin cannot verify KYC (compliance only)" "FORBIDDEN" "$AS_SVC
SELECT public.admin_set_investor_kyc('$T3A','$T3D','$T3U','verified',$YEAR,NULL);"
rbf_err "compliance officer cannot verify own KYC" "SELF_ACTION_FORBIDDEN" "$AS_SVC
SELECT public.admin_set_investor_kyc('$T3A','$T3C','$T3C','verified',$YEAR,NULL);"
rbf_err "compliance officer cannot set own category" "SELF_ACTION_FORBIDDEN" "$AS_SVC
SELECT public.admin_set_investor_category('$T3A','$T3C','$T3C','staff');"
rbf_err "verified needs a future expiry" "KYC_EXPIRY_REQUIRED" "$AS_SVC
SELECT public.admin_set_investor_kyc('$T3A','$T3C','$T3U','verified',NULL,NULL);"
rbf_err "member cannot UPDATE own kyc_status directly" "permission denied" "$(as "$T3U")
UPDATE public.investor_profiles SET kyc_status='verified', kyc_expires_at=$YEAR WHERE user_id=auth.uid();"
rbf_err "member cannot UPDATE own category directly" "permission denied" "$(as "$T3U")
UPDATE public.investor_profiles SET category='staff' WHERE user_id=auth.uid();"
rbf_err "member cannot INSERT a profile directly" "permission denied" "$(as "$T3U")
INSERT INTO public.investor_profiles (institution_id, user_id, kyc_status, kyc_expires_at) VALUES ('$T3A', auth.uid(), 'verified', $YEAR);"
check "compliance officer verifies KYC; audit row in the same txn without the note" \
  "$(rbf "$AS_SVC
SELECT public.admin_set_investor_kyc('$T3A','$T3C','$T3U','verified',$YEAR,'secret-note-t3');
RESET ROLE;
\o
SELECT p.kyc_status || '|' || (p.verified_by = '$T3C') || '|' || (p.kyc_note = 'secret-note-t3') || '|' ||
       (SELECT count(*) FROM public.audit_log a WHERE a.action='investor.kyc_set' AND a.entity='investor_profile' AND a.company_id IS NULL AND a.metadata->>'user_id'='$T3U' AND a.metadata->>'new_status'='verified' AND a.metadata->>'old_status'='pending' AND a.created_at = now()) || '|' ||
       (SELECT count(*) FROM public.audit_log a WHERE a.metadata->>'user_id'='$T3U' AND (a.metadata::text LIKE '%secret-note-t3%' OR a.metadata ? 'note' OR a.metadata ? 'kyc_note'))
  FROM public.investor_profiles p WHERE p.institution_id='$T3A' AND p.user_id='$T3U';")" \
  "verified|true|true|1|0"
check "category change is audited with old/new category" \
  "$(rbf "$AS_SVC
SELECT public.admin_set_investor_category('$T3A','$T3C','$T3U','staff');
RESET ROLE;
\o
SELECT (SELECT category FROM public.investor_profiles WHERE institution_id='$T3A' AND user_id='$T3U') || '|' || (SELECT count(*) FROM public.audit_log WHERE action='investor.category_set' AND metadata->>'new_category'='staff' AND metadata->>'user_id'='$T3U');")" \
  "staff|1"
check "platform_admin crosses institutions and is flagged as bypass" \
  "$(rbf "$AS_SVC
SELECT public.admin_set_investor_kyc('$T3B','$ADMIN','$T3X','rejected',NULL,NULL);
RESET ROLE;
\o
SELECT (SELECT kyc_status FROM public.investor_profiles WHERE institution_id='$T3B' AND user_id='$T3X') || '|' || (SELECT metadata->>'platform_admin_bypass' FROM public.audit_log WHERE action='investor.kyc_set' AND metadata->>'user_id'='$T3X');")" \
  "rejected|true"
check "admin_list_investor_profiles returns no email" \
  "$(rbf "$AS_SVC
\o
SELECT (public.admin_list_investor_profiles('$T3A','$T3C'))::text LIKE '%@%';")" "f"

section "T (e) eligibility rules: insert-only, CHECKs, versioning (rolled back)"
rbf_err "rules cannot be UPDATEd (even by the owner)" "ELIGIBILITY_RULES_INSERT_ONLY" "UPDATE public.eligibility_rules SET per_offering_cap = 5 WHERE institution_id='$T3A';"
rbf_err "rules cannot be DELETEd while the institution exists" "ELIGIBILITY_RULES_INSERT_ONLY" "DELETE FROM public.eligibility_rules WHERE institution_id='$T3A';"
rbf_err "authenticated cannot INSERT rules" "permission denied" "$(as "$T3D")
INSERT INTO public.eligibility_rules (institution_id, version) VALUES ('$T3A', 9);"
rbf_err "unknown category rejected" "eligibility_rules_categories_check" "INSERT INTO public.eligibility_rules (institution_id, version, allowed_categories) VALUES ('$T3A', 9, ARRAY['vip']);"
rbf_err "min_kyc_status other than verified rejected" "eligibility_rules_min_kyc_check" "INSERT INTO public.eligibility_rules (institution_id, version, min_kyc_status) VALUES ('$T3A', 9, 'pending');"
rbf_err "unknown kyc_verifier rejected" "eligibility_rules_verifier_check" "INSERT INTO public.eligibility_rules (institution_id, version, kyc_verifier) VALUES ('$T3A', 9, 'oracle');"
rbf_err "zero annual cap rejected" "eligibility_rules_annual_cap_check" "INSERT INTO public.eligibility_rules (institution_id, version, per_investor_annual_cap) VALUES ('$T3A', 9, 0);"
rbf_err "negative offering cap rejected" "eligibility_rules_offering_cap_check" "INSERT INTO public.eligibility_rules (institution_id, version, per_offering_cap) VALUES ('$T3A', 9, -1);"
rbf_err "offering pct above 100 rejected" "eligibility_rules_offering_pct_check" "INSERT INTO public.eligibility_rules (institution_id, version, per_offering_cap_pct) VALUES ('$T3A', 9, 101);"
rbf_err "invalid category via publish RPC rejected" "eligibility_rules_categories_check" "$AS_SVC
SELECT public.admin_publish_eligibility_rule('$T3A','$T3D',ARRAY['vip'],NULL,NULL,NULL,NULL,NULL);"
rbf_err "a member cannot publish rules" "FORBIDDEN" "$AS_SVC
SELECT public.admin_publish_eligibility_rule('$T3A','$T3U',NULL,NULL,NULL,NULL,NULL,NULL);"
check "publish increments the version and audits it" \
  "$(rbf "$AS_SVC
SELECT (public.admin_publish_eligibility_rule('$T3A','$T3D',ARRAY['staff'],NULL,NULL,1000,NULL,NULL))->>'version' AS v1 \gset
SELECT (public.admin_publish_eligibility_rule('$T3A','$T3D',NULL,NULL,NULL,NULL,500,10))->>'version' AS v2 \gset
RESET ROLE;
\o
SELECT :'v1' || '|' || :'v2' || '|' || (SELECT max(version) FROM public.eligibility_rules WHERE institution_id='$T3A') || '|' || (SELECT count(*) FROM public.audit_log WHERE action='eligibility_rule.publish' AND entity='eligibility_rule' AND metadata->>'institution_id'='$T3A');")" \
  "2|3|3|2"

section "T (f) conflict declarations (rolled back)"
rbf_err "direct INSERT into conflict_declarations denied" "permission denied" "$(as "$T3U")
INSERT INTO public.conflict_declarations (institution_id, user_id, counterparty, relationship) VALUES ('$T3A', auth.uid(), 'x', 'other');"
rbf_err "direct UPDATE of conflict_declarations denied" "permission denied" "$(as "$T3U")
UPDATE public.conflict_declarations SET details='x' WHERE user_id=auth.uid();"
rbf_err "direct DELETE of conflict_declarations denied" "permission denied" "$(as "$T3U")
DELETE FROM public.conflict_declarations WHERE user_id=auth.uid();"
rbf_err "declare for a foreign institution is FORBIDDEN" "FORBIDDEN" "$(as "$T3U")
SELECT public.declare_conflict('$T3B', NULL, 'x', 'other', NULL);"
rbf_err "declare against another institution's company is TARGET_NOT_FOUND" "TARGET_NOT_FOUND" "$(as "$T3U")
SELECT public.declare_conflict('$T3A', '$T3CB', NULL, 'advisor', NULL);"
rbf_err "unknown relationship rejected" "conflict_declarations_relationship_check" "$(as "$T3U")
SELECT public.declare_conflict('$T3A', '$T3CA', NULL, 'lover', NULL);"
check "declare then withdraw sets only withdrawn_at; owner-only; once" \
  "$(rbf "$(as "$T3U")
SELECT public.declare_conflict('$T3A', '$T3CA', NULL, 'advisor', 'details t3') AS cid \gset
RESET ROLE;
SELECT (to_jsonb(c) - 'withdrawn_at')::text AS before FROM public.conflict_declarations c WHERE c.id = :'cid' \gset
$(as "$T3X")
SELECT count(*) AS seen_by_other FROM public.conflict_declarations \gset
$(as "$T3U")
SELECT public.withdraw_conflict(:'cid');
RESET ROLE;
\o
SELECT c.user_id = '$T3U' AND c.institution_id = '$T3A' AND c.company_id = '$T3CA', ((to_jsonb(c) - 'withdrawn_at')::text = :'before'), c.withdrawn_at IS NOT NULL, :'seen_by_other'
  FROM public.conflict_declarations c WHERE c.id = :'cid';")" \
  "t|t|t|0"
rbf_err "another user cannot withdraw someone's declaration" "TARGET_NOT_FOUND" "$(as "$T3U")
SELECT public.declare_conflict('$T3A', NULL, 'Acme', 'family', NULL) AS cid \gset
$(as "$T3X")
SELECT public.withdraw_conflict(:'cid');"
rbf_err "withdrawing twice is TARGET_NOT_FOUND" "TARGET_NOT_FOUND" "$(as "$T3U")
SELECT public.declare_conflict('$T3A', NULL, 'Acme', 'family', NULL) AS cid \gset
SELECT public.withdraw_conflict(:'cid');
SELECT public.withdraw_conflict(:'cid');"
check "compliance lists declarations through the RPC; a member cannot" \
  "$(rbf "$(as "$T3U")
SELECT public.declare_conflict('$T3A', NULL, 'Acme', 'family', NULL);
$AS_SVC
\o
SELECT jsonb_array_length(public.admin_list_conflict_declarations('$T3A','$T3C'));")" "1"
rbf_err "member cannot list declarations" "FORBIDDEN" "$AS_SVC
SELECT public.admin_list_conflict_declarations('$T3A','$T3U');"

section "T (g) eligibility reason codes (rolled back)"
# elig <setup sql> <uid> <inst> -> "code|reasons"
elig() { rbf "$1
$AS_SVC
\o
SELECT r->>'code' || '|' || (r->'reasons')::text FROM public.investor_eligibility('$2','$3') r;"; }
check "pending, no category" "$(elig "" "$T3U" "$T3A")" 'NOT_ELIGIBLE|["KYC_PENDING", "CATEGORY_NOT_ALLOWED"]'
check "no profile counts as KYC_PENDING" "$(elig "UPDATE public.investor_profiles SET category='staff' WHERE user_id='$T3U';
DELETE FROM public.investor_profiles WHERE institution_id='$T3A' AND user_id='$T3U';" "$T3U" "$T3A")" \
  'NOT_ELIGIBLE|["KYC_PENDING", "CATEGORY_NOT_ALLOWED"]'
check "verified + allowed category is ELIGIBLE" "$(elig "UPDATE public.investor_profiles SET category='staff', kyc_status='verified', kyc_expires_at=$YEAR WHERE institution_id='$T3A' AND user_id='$T3U';" "$T3U" "$T3A")" \
  'ELIGIBLE|[]'
check "rejected" "$(elig "UPDATE public.investor_profiles SET category='staff', kyc_status='rejected' WHERE institution_id='$T3A' AND user_id='$T3U';" "$T3U" "$T3A")" \
  'NOT_ELIGIBLE|["KYC_REJECTED"]'
check "stored expired" "$(elig "UPDATE public.investor_profiles SET category='staff', kyc_status='expired' WHERE institution_id='$T3A' AND user_id='$T3U';" "$T3U" "$T3A")" \
  'NOT_ELIGIBLE|["KYC_EXPIRED"]'
check "verified past its expiry is KYC_EXPIRED" "$(elig "UPDATE public.investor_profiles SET category='staff', kyc_status='verified', kyc_expires_at=now() - interval '1 day' WHERE institution_id='$T3A' AND user_id='$T3U';" "$T3U" "$T3A")" \
  'NOT_ELIGIBLE|["KYC_EXPIRED"]'
check "category outside the latest rule" "$(elig "UPDATE public.investor_profiles SET category='student', kyc_status='verified', kyc_expires_at=$YEAR WHERE institution_id='$T3A' AND user_id='$T3U';
INSERT INTO public.eligibility_rules (institution_id, version, allowed_categories) VALUES ('$T3A', 2, ARRAY['staff']);" "$T3U" "$T3A")" \
  'NOT_ELIGIBLE|["CATEGORY_NOT_ALLOWED"]'
check "non-member is NOT_MEMBER" "$(elig "" "$T3X" "$T3A")" 'NOT_ELIGIBLE|["NOT_MEMBER"]'
check "caps unset means no cap" "$(rbf "$AS_SVC
\o
SELECT (public.investor_eligibility('$T3U','$T3A'))->'caps' = '{\"per_offering_cap\": null, \"per_offering_cap_pct\": null, \"per_investor_annual_cap\": null}'::jsonb;")" "t"

section "T (h) nothing left behind"
su_eq "phase 3 fixtures were rolled back" "0|0|0" \
  "SELECT (SELECT count(*) FROM public.institutions WHERE slug LIKE 't3-%') || '|' || (SELECT count(*) FROM auth.users WHERE email LIKE 't3_@test.local') || '|' || (SELECT count(*) FROM public.conflict_declarations);"
su_eq "every institution has a rule and every member a profile" "0|0" \
  "SELECT (SELECT count(*) FROM public.institutions i WHERE NOT EXISTS (SELECT 1 FROM public.eligibility_rules r WHERE r.institution_id=i.id)) || '|' || (SELECT count(*) FROM public.institution_members m WHERE NOT EXISTS (SELECT 1 FROM public.investor_profiles p WHERE p.institution_id=m.institution_id AND p.user_id=m.user_id));"
