# المرحلة 2 – الشريحة 1: خطوات المالك (المؤسسات + إعدادات الحوكمة الشرعية + البوابة)

هذه الشريحة لا تغيّر أي سلوك ظاهر. المؤسسة الافتراضية تُضبط على `mode = 'mandatory'`، وكل العلامات والطلبات على `shariah_required = true`، فتبقى قواعد النشر والشراء والمطابقة كما هي تمامًا.
الكود المدموج لا يستدعي أي كائن جديد في قاعدة البيانات. لذلك يمكن دمجه قبل تطبيق الترحيلات أو بعده.

## 1. ترتيب التطبيق

طبّق الملفات عبر أداة ترحيل Lovable كما هي حرفيًا (byte-for-byte)، بالترتيب التالي، **بعد** `20261015090000_private_lockdown_anon.sql`:

1. `supabase/migrations/20261020090000_institutions_tenancy.sql` (`institutions`، `institution_members`، `companies.institution_id`، `is_institution_member`، `is_institution_admin`)
2. `supabase/migrations/20261020090100_institution_shariah_settings.sql` (`institution_shariah_settings`، `shariah_required` على `brands` و`product_submissions`)
3. `supabase/migrations/20261020090200_shariah_gate.sql` (`shariah_gate`، `shariah_buy_blocked`، والدوال المساعدة)
4. `supabase/migrations/20261020090300_shariah_gate_couplings.sql` (إعادة تعريف `set_instrument_published` و`approve_listing` و`match_order` و`shariah_decisions_enforce` بحيث تستدعي البوابة)

كل ملف يحتوي على كتلة تحقق ذاتي (self-check). إذا فشلت، يُلغى الملف كاملًا. **لا تنتقل إلى الملف التالي قبل أن ينجح الملف الحالي.**

## 2. استعلامات التحقق بعد التطبيق

```sql
-- مؤسسة افتراضية واحدة، وكل الشركات مربوطة بها
SELECT count(*) FROM public.institutions;                                  -- 1
SELECT count(*) FROM public.companies WHERE institution_id IS NULL;        -- 0

-- العضويات المُرحّلة
SELECT role, count(*) FROM public.institution_members GROUP BY role;

-- الإعدادات الافتراضية تحافظ على السلوك الحالي
SELECT mode, default_required, trading_effect FROM public.institution_shariah_settings;
-- mandatory | true | block_buys

-- لا يوجد صف غير مطلوب شرعيًا
SELECT count(*) FROM public.brands WHERE shariah_required IS NOT TRUE;               -- 0
SELECT count(*) FROM public.product_submissions WHERE shariah_required IS NOT TRUE;  -- 0

-- anon بلا أي صلاحية على الكائنات الجديدة
SELECT table_name, privilege_type FROM information_schema.role_table_grants
WHERE grantee = 'anon'
  AND table_name IN ('institutions','institution_members','institution_shariah_settings'); -- 0 صفوف

-- عيّنة من نتائج البوابة: يجب أن تطابق الحكم الحالي لكل رمز
SELECT symbol, public.current_shariah_status(symbol) AS ruling, public.shariah_gate_symbol(symbol) AS gate
FROM public.brands ORDER BY symbol LIMIT 20;
```

اختبار يدوي سريع: يجب أن يبقى إيقاف الشراء على رمز حكمه `non_halal` كما كان، وأن يبقى النشر بلا حكم شرعي مرفوضًا.

## 3. سياسة التراجع (roll-forward فقط)

- لا تعدّل ملفًا بعد تطبيقه، ولا تحذفه، ولا تعِد كتابة تاريخ Git.
- إذا ظهرت مشكلة بعد التطبيق، أنشئ ترحيلًا جديدًا بتاريخ لاحق. مثال: لإرجاع دوال الربط (couplings) إلى أجسامها السابقة، انسخ تعريفاتها من `20261008030000` و`20260926101000` و`20260926101600` و`20260924100200` كما هي.
- الجداول والأعمدة الجديدة لا تؤثر في السلوك ما دام الوضع `mandatory` و`shariah_required = true`، فلا داعي لحذفها عند التراجع.
- لا تغيّر `mode` أو `shariah_required` على بيانات حقيقية في هذه الشريحة، لأن تقرير السلامة (`published_ready`) ما زال يتطلب حكمًا شرعيًا لكل علامة منشورة.

## 4. التحقق محليًا

```bash
bash supabase/tests/run.sh   # السطر الأخير: ALL DATABASE SECURITY CHECKS PASSED
```
