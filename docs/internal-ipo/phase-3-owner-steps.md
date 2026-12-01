# المرحلة 3 (جزئية): خطوات المالك (Phase 3 partial owner steps)

> **الحالة: جزئية (partial)، وليست منجزة.** معايير الخروج للمرحلة 3 في `roadmap-v2.md` (SSO وMFA حيّان، وبحث مقسّم إلى صفحات، وحدود معدل تفشل مغلقة) **لم تتحقق**. هذه الشريحة تضيف نموذج الأهلية والأدوار فقط، ولا تفرض الأهلية على التداول (يفرضها الاكتتاب في المرحلة 8).

## 1. ترتيب التطبيق (عبر أداة الترحيل في Lovable، حرفيًا byte-for-byte)

بعد `20261101090200_institution_admin_rpcs.sql` وبهذا الترتيب فقط، كل ملف كما هو دون أي تعديل:

1. `20261201090000_institution_role_permissions.sql`: يضيف قيمة `compliance_officer` إلى `institution_role` فقط (`ADD VALUE IF NOT EXISTS`). لا يستخدمها أي سطر آخر في الملف.
2. `20261201090100_role_permissions_matrix.sql`: جدول `role_permissions` (دور ← إجراء) مع بذوره، و`_actor_can` (service_role فقط) و`can(_action, _inst)` (للمستخدمين المسجّلين، ترجع false بدل الخطأ).
3. `20261201090200_investor_profiles_eligibility.sql`: `investor_profiles` و`eligibility_rules` (إدراج فقط، بإصدارات) و`conflict_declarations`، مع بذر القاعدة v1 لكل مؤسسة وملف `pending` لكل عضو، ومشغّلات للمؤسسات والأعضاء الجدد.
4. `20261201090300_investor_eligibility_fn_and_admin_rpcs.sql`: `investor_eligibility` و`get_my_eligibility` ودوال الامتثال الإدارية (service_role فقط) و`declare_conflict`/`withdraw_conflict`، وكل تغيير يُسجَّل في `audit_log` داخل المعاملة نفسها.

إذا فشل ملف في التحقق الذاتي (self-check)، توقّف ولا تطبّق ما بعده. لا تُعدَّل الملفات بعد تطبيقها؛ أي إصلاح يكون في ترحيل جديد بتاريخ لاحق.

قبل التطبيق، تعرض الواجهة «بانتظار تحديث قاعدة البيانات» (`PENDING_DB_UPDATE`) في بطاقة الأهلية، وتُخفى علامة تبويب الامتثال في `/admin/investors` بدل أن تنكسر.

## 2. بعد التطبيق: تعيين مسؤول امتثال

لا يوجد مسؤول امتثال افتراضي. يعيّن مدير المنصة الدور لعضو في المؤسسة (يمكن لمدير المنصة القيام بالتحقق بنفسه، ويُسجَّل ذلك بـ `platform_admin_bypass = true`). لا يستطيع أحد تغيير حالة KYC أو فئته بنفسه (`SELF_ACTION_FORBIDDEN`).

## 3. التحقق بعد التطبيق (verification SQL)

```sql
-- القيمة الجديدة في التعداد → 1
SELECT count(*) FROM pg_enum e JOIN pg_type t ON t.oid = e.enumtypid
WHERE t.typname = 'institution_role' AND e.enumlabel = 'compliance_officer';

-- المصفوفة مبذورة → > 0
SELECT count(*) FROM public.role_permissions;

-- كل مؤسسة لها قاعدة v1 → 0
SELECT count(*) FROM public.institutions i
WHERE NOT EXISTS (SELECT 1 FROM public.eligibility_rules r WHERE r.institution_id = i.id AND r.version = 1);

-- كل عضو له ملف مستثمر → 0
SELECT count(*) FROM public.institution_members m
WHERE NOT EXISTS (SELECT 1 FROM public.investor_profiles p
                  WHERE p.institution_id = m.institution_id AND p.user_id = m.user_id);

-- لا صلاحية EXECUTE لـ anon على الدوال الجديدة → 0
SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.proname IN ('can','_actor_can','investor_eligibility','get_my_eligibility',
                    'admin_list_investor_profiles','admin_set_investor_kyc','admin_set_investor_category',
                    'admin_get_eligibility_rules','admin_publish_eligibility_rule',
                    'admin_list_conflict_declarations','declare_conflict','withdraw_conflict')
  AND has_function_privilege('anon', p.oid, 'EXECUTE');

-- الدوال الإدارية ليست قابلة للتنفيذ من authenticated → 0
SELECT count(*) FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public' AND p.proname LIKE 'admin\_%investor%'
  AND has_function_privilege('authenticated', p.oid, 'EXECUTE');

-- القواعد للإدراج فقط: داخل معاملة تُلغى، يجب أن يفشل التحديث
-- BEGIN; UPDATE public.eligibility_rules SET version = version; ROLLBACK;  -- متوقع: خطأ
```

المتوقع بعد التطبيق مباشرة: كل الأعضاء بحالة `pending`، فيظهرون «غير مؤهلين» (`KYC_PENDING`). هذا لا يمنع التداول اليوم، والنص في الواجهة يقول ذلك صراحة.

محليًا: `bash supabase/tests/run.sh` يجب أن ينتهي بـ `ALL DATABASE SECURITY CHECKS PASSED` (يشمل `supabase/tests/extra/t_phase3_eligibility.sh`).

## 4. بنود خارطة الطريق المؤجلة (غير منفّذة في هذه الشريحة)

- الأدوار `shariah_secretary` و`shariah_scholar` (بديلًا مؤسسيًا لـ `shariah_board` العام) و`treasury_operator`.
- تعدد الأدوار لكل عضوية (multiple roles per membership)، وإيقاف `trader` و`brand_manager`.
- SSO عبر OIDC/SAML مع قائمة نطاقات، وMFA مع فحص aal2 للأدوار المميزة (ينتظر قرار المالك رقم 2).
- مسارات التخطيط حسب المنطقة (`_admin`، `_committee`، `_issuer`، `_participant`، `_shariah`) مع beforeLoad و403، ومهلة الخمول.
- بناء قائمة التنقل من خريطة الصلاحيات (capability map).
- حدود معدل فاشلة مغلقة لرفع وتنزيل مستندات KYC.
- حاوية تخزين خاصة لمستندات KYC (لا أعمدة مستندات ولا bucket في هذه الشريحة؛ مستندات KYC لا تُرسَل أبدًا إلى المساعد).
- البحث الإداري عن المستثمرين بالبادئة والاسم مع تقسيم الصفحات، وإعادة الاعتماد وسياسة المغادرين، وتحويل طلب الوصول إلى SSO.
- فرض الأهلية والحدود (`CAP_EXCEEDED`) على الاكتتاب: المرحلة 8. وتمرير إجراءات الأهلية عبر maker-checker: المرحلة 4.

الإعدادات المفتوحة بانتظار قرار المالك موثّقة في `phase-3-eligibility-settings.md`.
