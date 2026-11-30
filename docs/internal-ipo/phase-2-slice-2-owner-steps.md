# المرحلة 2 – الشريحة 2: خطوات المالك (Phase 2 slice 2 owner steps)

## 1. ترتيب التطبيق (عبر أداة الترحيل في Lovable، حرفيًا byte-for-byte)

بعد `20261020090300` وبهذا الترتيب فقط، كل ملف كما هو دون أي تعديل:

1. `20261101090000_shariah_gate_readers.sql`: يجعل `integrity_report` (`published_ready`) و`review_submission` يقرآن البوابة الشرعية، ويضيف `public_shariah_gates()` (للمستخدمين المسجّلين فقط، دون anon).
2. `20261101090050_shariah_required_write_path.sql`: يشتق `shariah_required` لطلب الإدراج من وضع مؤسسة الشركة، ويجعل `approve_listing` ينسخه إلى `brands.shariah_required` قبل فحص البوابة.
3. `20261101090100_institution_scoped_reads.sql`: يقصر القراءات (العلامات، الشركات، الأوامر، الصفقات، المراكز، ودوال `public_*`) على مؤسسة المستخدم. **يتطلب موافقة المالك أولًا.**
4. `20261101090200_institution_admin_rpcs.sql`: دوال إدارة المؤسسة (service_role فقط)، وكل تغيير يُسجَّل في `audit_log` داخل المعاملة نفسها.

إذا فشل ملف في التحقق الذاتي (self-check)، توقّف ولا تطبّق ما بعده.

## 2. موافقة مطلوبة قبل الخطوة 3

يغيّر `20261101090100` السلوك: يضيف **كل مستخدم حالي** إلى المؤسسة الافتراضية (`00000000-0000-0000-0000-000000000001`) بصفة `member`، ويضيف المشغّل `trg_auth_user_default_institution` الذي يضم كل مستخدم جديد إليها. ما دامت هناك مؤسسة واحدة، تبقى القراءات كما هي اليوم. أما إذا أُنشئت مؤسسة ثانية، فلن يرى أعضاء المؤسسة الافتراضية بياناتها. مدير المنصة (`platform_admin`) يحتفظ برؤية شاملة.

## 3. تحذير: لا تُعِد تشغيل `20261020090100` أبدًا

**لا تُعِد تطبيق `20261020090100_institution_shariah_settings.sql`** بعد أن يوجد أي طلب إدراج أو علامة بقيمة `shariah_required = false`، أي بعد أي استخدام للوضع الاختياري (optional). التحقق الذاتي في ذلك الملف يفترض أن كل الصفوف `true`، فيُجهض الترحيل (abort). المسار الصحيح هو التقدّم للأمام فقط (roll forward): أي إصلاح يكون في ترحيل جديد بتاريخ لاحق، ولا يُعدَّل ترحيل سبق تطبيقه ولا يُعاد تشغيله.

## 4. معنى الوضع الاختياري (optional) و«غير خاضع للفحص الشرعي»

- **إلزامي (mandatory)**، وهو وضع المؤسسة الافتراضية: قاعدة البيانات تفرض `shariah_required = true`، والسلوك مطابق لما قبل الشريحة.
- **اختياري (optional)**: يظهر للمُصدِر في معالج الإدراج مفتاح «طلب مراجعة شرعية»، وقيمته الافتراضية `default_required`. إذا أُدرج طلب اختار فيه المُصدِر عدم طلب المراجعة (optional(false))، ينسخ `approve_listing` القيمة إلى العلامة فتصبح `brands.shariah_required = false`، وتعطي البوابة `not_applicable`، وتُعرض الأداة بوصف **«غير خاضع للفحص الشرعي» / "Not Shariah-screened"**. هذه حالة مستقلة ولا تُعرض أبدًا بوصفها «غير متوافق».
- **معطّل (disabled)**: تُخفى واجهة الشريعة، والبوابة تعطي `not_applicable` من الوضع نفسه. تبقى `shariah_required = true` مخزّنة، فإذا أُعيد الوضع لاحقًا إلى إلزامي عادت الأدوات خاضعة للبوابة، وهذا مقصود.

## 5. التحقق بعد التطبيق (verification SQL)

```sql
-- كل مستخدم عضو في مؤسسة واحدة على الأقل → 0
SELECT count(*) FROM auth.users u
WHERE NOT EXISTS (SELECT 1 FROM public.institution_members m WHERE m.user_id = u.id);

-- المؤسسة الافتراضية ما زالت إلزامية → mandatory | block_buys
SELECT mode, trading_effect FROM public.institution_shariah_settings
WHERE institution_id = '00000000-0000-0000-0000-000000000001';

-- تحت الوضع الإلزامي لا توجد صفوف false → 0 | 0
SELECT (SELECT count(*) FROM public.product_submissions WHERE shariah_required = false) AS subs_false,
       (SELECT count(*) FROM public.brands WHERE shariah_required = false) AS brands_false;

-- لا صلاحية EXECUTE لـ anon → false | false | false
SELECT has_function_privilege('anon', 'public.public_shariah_gates()', 'EXECUTE'),
       has_function_privilege('anon', 'public.admin_update_institution_settings(uuid,uuid,text,text,text,boolean,integer,text)', 'EXECUTE'),
       has_function_privilege('authenticated', 'public.admin_update_institution_settings(uuid,uuid,text,text,text,boolean,integer,text)', 'EXECUTE');

-- الدوال الجديدة SECURITY DEFINER مع search_path مثبّت
SELECT proname, prosecdef, proconfig FROM pg_proc
WHERE pronamespace = 'public'::regnamespace
  AND proname IN ('public_shariah_gates', 'product_submissions_shariah_required_guard',
                  'approve_listing', 'admin_update_institution_settings');

-- المشغّل موجود
SELECT tgname FROM pg_trigger WHERE tgname = 'trg_auth_user_default_institution';

-- تغييرات الإعدادات مسجّلة
SELECT action, created_at FROM public.audit_log
WHERE action ILIKE '%institution%' ORDER BY created_at DESC LIMIT 5;
```

في الواجهة افتح `/admin/ops?tab=institution` (وقسم إعدادات المؤسسة في `/workspace`)، ويجب أن يختفي إشعار «بانتظار تحديث قاعدة البيانات».

## 6. قبل التطبيق (السلامة الحية)

يعمل التطبيق بالسلوك الحالي إلى أن تُطبَّق الترحيلات. إذا كانت الدالة غير موجودة (`PGRST202` / `42883`) أو كان العمود غير موجود (`PGRST204`)، تكتشف ذلك `src/lib/supabase/missing-rpc.ts` و`src/lib/db/missing-object.ts`، فتعرض لوحة المؤسسة إشعار «بانتظار تحديث قاعدة البيانات» للقراءة فقط، ويتصرف معالج الإدراج كما في الوضع الإلزامي، وتعتمد الوسوم الشرعية على الحكم الساري.

## 7. التحقق محليًا

`bash supabase/tests/run.sh` يجب أن ينتهي بـ `ALL DATABASE SECURITY CHECKS PASSED` (ويشمل `supabase/tests/extra/s_institution_scoping.sh` و`s_institution_isolation_admin.sh`).
