# Phase 1 private lockdown: owner steps / خطوات المالك لإغلاق المرحلة 1

Migration: `supabase/migrations/20261015090000_private_lockdown_anon.sql`.
See `docs/database-migrations.md` for how migrations are applied.

## Order matters / الترتيب مهم

1. **Merge the code first** and let Lovable republish. The new code reads all
   market data as the signed-in user, so it works both before and after the
   migration.
   **ادمج الكود أولًا** وانتظر إعادة النشر في Lovable. الكود الجديد يقرأ بيانات
   السوق بصفة المستخدم المسجّل، فيعمل قبل الـ migration وبعدها.
2. **Then apply the migration byte-for-byte** through Lovable's migration tool
   (paste the whole file unchanged, in filename order after every earlier file).
   **ثم طبّق الـ migration حرفيًا** عبر أداة الـ migration في Lovable (الصق الملف
   كاملًا دون تعديل، وبترتيب أسماء الملفات بعد كل ما سبقه).
3. If the migration fails with `PRIVATE_LOCKDOWN_FAILED`, nothing was applied
   (the transaction rolls back). Send the full error text to engineering; do not
   edit the file.
   إذا فشلت برسالة `PRIVATE_LOCKDOWN_FAILED` فلم يُطبّق شيء. أرسل نص الخطأ كاملًا
   للفريق التقني ولا تعدّل الملف.

## Check warnings / راجع التحذيرات

In the migration output look for `WARNING` lines:
ابحث في مخرجات التطبيق عن أسطر `WARNING`:

- `DEFAULT_PRIVS_SKIPPED ...`: default privileges for future objects were not
  changed for that role. Report it; existing objects are still locked.
  لم تُعدّل الصلاحيات الافتراضية للكائنات المستقبلية لذلك الدور؛ أبلغ عنه.
- `STORAGE_BUCKET_SKIPPED`, `STORAGE_GRANT_SKIPPED`, `STORAGE_POLICY_SKIPPED`:
  storage could not be changed. In Supabase Storage make bucket
  `submission-docs` private by hand and report the warning.
  تعذّر تعديل التخزين؛ اجعل حاوية `submission-docs` خاصة يدويًا وأبلغ عن التحذير.

## Verify SQL / استعلامات التحقق

Run each in the SQL editor. Expected result shown after `--`.
شغّل كل استعلام في محرر SQL، والنتيجة المتوقعة بعد `--`.

```sql
-- 1. anon column privileges: expect 0
SELECT count(*) FROM information_schema.column_privileges
WHERE grantee = 'anon' AND table_schema = 'public';

-- 2. policies still open to anon/public: expect 0
SELECT count(*) FROM pg_policies
WHERE schemaname = 'public' AND roles && ARRAY['anon','public']::name[];

-- 3. functions anon can execute (extension and trigger functions excluded): expect 0
SELECT count(*) FROM pg_proc p
JOIN pg_namespace n ON n.oid = p.pronamespace
WHERE n.nspname = 'public'
  AND p.prokind IN ('f', 'p')
  AND p.prorettype NOT IN ('trigger'::regtype, 'event_trigger'::regtype)
  AND NOT EXISTS (SELECT 1 FROM pg_depend d
                  WHERE d.classid = 'pg_proc'::regclass AND d.objid = p.oid AND d.deptype = 'e')
  AND has_function_privilege('anon', p.oid, 'EXECUTE');

-- 4. signed-in users keep the RLS helper: expect true
SELECT has_function_privilege('authenticated', 'public.has_role(uuid,app_role)', 'EXECUTE');

-- 5. submission-docs bucket is private: expect false
SELECT public FROM storage.buckets WHERE id = 'submission-docs';
```

Any other result: stop and report it. / أي نتيجة أخرى: توقّف وأبلغ.

## Smoke test / اختبار سريع

1. Signed in: open `/market`, an instrument page and `/trade/<symbol>`, then do a
   **hard refresh** (Ctrl/Cmd+Shift+R) on each. Figures load, no error.
   وأنت مسجّل: افتح `/market` وصفحة أداة و`/trade/<symbol>` ثم **حدّث تحديثًا كاملًا**
   في كل صفحة. تظهر البيانات دون خطأ.
2. Private window: `/` shows the landing page without figures; `/market`
   goes to sign-in; `/legal/*`, `/request-access` and password reset work.
   نافذة خاصة: `/` تعرض الصفحة الرئيسية دون أرقام، و`/market` تحوّل للدخول،
   وصفحات `/legal/*` وطلب الوصول واستعادة كلمة المرور تعمل.
3. `/sitemap.xml` lists only `/` and `/legal/*`.
   `/sitemap.xml` لا يذكر إلا `/` و`/legal/*`.

## Rollback / التراجع

Do not revert by editing the migration. If signed-in reads break, report the
failing page and the result of query 4; a forward fix migration is needed.
لا تتراجع بتعديل الملف. إذا تعطّلت القراءة للمسجّلين أبلغ بالصفحة ونتيجة الاستعلام 4؛
الحل migration تصحيحية جديدة.
