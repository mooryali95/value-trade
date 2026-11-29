# خطة تنفيذ المرحلة 0: الأسس والنظافة التقنية

> المصدر: `docs/internal-ipo/roadmap-v2.md`، أقسام المرحلة 0 والمرحلة 1 والقواعد العامة في §3. دُمجت في هذه الخطة سبع خطط فرعية بعد التحقق منها، وطُبّقت عليها كل ملاحظات المُحقِّقين.
> المسار المقترح للحفظ: `docs/internal-ipo/phase-0-plan.md`.

---

## 1. ملخص المرحلة والهدف

- **المدة:** من أسبوعين إلى ثلاثة أسابيع.
- **الهدف:** بناء مسار آمن تمر عبره كل المراحل التالية. يتحقق ذلك بخمسة أمور:
  1. كشف انحراف قاعدة البيانات الحية عن المستودع آليًا.
  2. بوابات CI حاجبة لا تكسر مزامنة Lovable.
  3. مصدر واحد لكل من الأدوار وفئات الأصول.
  4. بنية i18n قادرة على الجمع العربي والمعاملات.
  5. مُنسِّق موحّد للتواريخ والمبالغ، وتفكيك الملفات الضخمة، ومراقبة تشغيلية مع حماية لـ PII، وقاموس مصطلحات موسَّع، ومراجع خارطة الطريق محقَّقًا منها.

**القواعد الحاكمة:**
- لا تأخذ أي migration مفعولها إلا بعد تطبيقها يدويًا عبر Lovable، حرفًا بحرف وبترتيب أسماء الملفات. الدفع إلى git لا يطبّقها.
- لا يستدعي الكود أي دالة أو عمود قبل تطبيق الـ migration التي تنشئه.
- لا تُعدَّل أي migration سبق تطبيقها.
- لا يُعاد كتابة التاريخ: لا `force push` ولا `rebase` ولا `squash` لأي commit مدفوع.
- يبقى الفرع المتزامن مع Lovable سليمًا عند كل commit.
- لا تحريك للأرقام المالية الحية.

**الـ migrations الجديدة في هذه المرحلة، بترتيب التطبيق:**

| الترتيب | الملف | المهمة |
|---|---|---|
| 1 | `20261201000000_migration_ledger.sql` | MLD-2 |
| 2 | `20261201000100_asset_classes_reference.sql` | SS-4 |
| 3 | `20261201000200_submission_documents_sha256.sql` | OBS-5 |
| 4 (اختيارية، لاحقًا) | `20261202000000_integrity_report_drift.sql` | MLD-6 |

---

## 2. الوضع الحالي المُتحقق منه، مع تصحيحات على roadmap-v2

### قاعدة البيانات والترحيلات
- آخر migration في المستودع هي `20261008030000_offerings_all_classes_and_security_review.sql`. أقدم الملفات تبدأ بـ `20260707041401_<uuid>.sql` بأسماء Lovable ذات لاحقة UUID، والمجموع 58 ملفًا.
- الدالة `public.integrity_report()` (`20260926101200`) معرَّفة `SECURITY DEFINER` و`STABLE`، وصلاحية تنفيذها لـ `service_role` فقط (`REVOKE/GRANT` في السطرين 160 و161). تعيد 11 فحصًا.
- يستدعيها `health.functions.ts:25` عبر `rpc('integrity_report' as never)`، ويبني البادئة `integrity.` في السطر 114. تقسم `admin.health.tsx` في السطرين 67 و68 الصفوف على هذه البادئة.
- يطبّق `supabase/tests/run.sh` كل ملف بالأمر `psql -1 -f`، ولا يكتب في `supabase_migrations.schema_migrations`.
- يتحقق `extra/d_market_integrity.sh` من قائمة مفاتيح الفحص `I_KEYS`.
- كشف الانحراف اليوم يدوي، وفق القاعدة 4 في `docs/database-migrations.md`.

**تصحيحات على roadmap-v2:**
- الاسم `20261201_000_migration_ledger.sql` في السطر 188 خاطئ، لأن النسخة تُقرأ من الأرقام قبل أول `_`. الاسم الصحيح `20261201000000_migration_ledger.sql`.
- آخر تعريف لـ `review_submission` في `20260926101800_final_low_fixes.sql`، لا في `101000`.
- آخر تعريف لكل من `set_instrument_published` و`product_submissions_guard` في `20261008030000`.
- `match_order` في `101600` و`post_cash_movement` في `100600`، وهذا صحيح.
- المسار المفضَّل قراءة `supabase_migrations.schema_migrations` التي يكتب فيها Lovable، ومقارنتها بـ manifest في المستودع، بدل جدول `schema_migrations_applied` منفصل. يحسم MLD-0 صلاحية القراءة، وإن تعذّرت يُعتمد المسار البديل مع تحديث قاعدة التأليف.
- قائمة فئات الأصول مكررة حرفيًا في قيدَي `CHECK` (`20261007120000`، السطران 4 و8، وكلاهما `NOT VALID`). وتظهر أيضًا في قائمتَي `NOT IN`، الأولى في `set_instrument_published` (السطر 38) والثانية في `product_submissions_guard` (السطر 95). القائمة الثانية غائبة عن الخارطة.
- منح `anon` صلاحية `SELECT` على `shariah_decisions` في `20260708090828:72` و`20260924100100:72` مؤكد. في `20260925100000:444-446` يوجد `REVOKE ALL` يتبعه `GRANT` على 7 أعمدة. لذلك يجب أن يُلغي إجراء المرحلة 1 منح الأعمدة أيضًا.

### CI
- `lint:a11y` حاجب في `a11y.yml`، لكنه يعمل على PR و`workflow_dispatch` فقط، ولا يعمل ليليًا.
- ESLint الكامل في `ci.yml` غير حاجب (`continue-on-error: true`).
- `package.json:11` يعرّف `"lint": "eslint ."`، وفيه قاعدة `prettier/prettier` بمستوى error.
- الاختبار `rls-cross-tenant.test.ts` مُتخطّى دائمًا (`describe.skip`)، لأن CI لا يضبط المتغيرات اللازمة له.
- `security.sh` (1,090 سطرًا) يحمّل `extra/*.sh` تلقائيًا بالترتيب الأبجدي، ويعمل على PG16 في الـ job المسمى `db-security`.
- `bun-version: latest` و`pip install playwright` غير مثبَّتي الإصدار.

### مصادر الحقيقة
- `src/lib/market/asset-classes.ts` هو المصدر في TS.
- الأدوار مكررة. المصدر في DB هو `app_role` و`company_role`. في TS تتكرر في `roles.functions.ts:4-11` و`role-labels.ts:10,13`، وفي مصفوفات `z.enum` داخل `invitations.functions.ts:27` و`company.functions.ts:99,148` و`access-requests.functions.ts:226`، وفي `company.settings.tsx:104,115,186,528`.
- `types.ts` يصدّر `Constants` في السطر 1968، فيمكن استخدام `Constants.public.Enums` مباشرة.
- مجلد `drizzle/` نسخ مطابقة لملفي migration، ولا يستورده أي ملف في `src`.

### i18n
- `ar.ts` و`en.ts` يحتويان 1444 مفتاحًا لكل منهما. هذا يحقق رقم الخارطة الذي كانت قد وسمته بأنه "غير مُتحقق منه".
- `t(k: Key)` مُنمَّط، فالمفتاح الناقص يُكتشف عند الترجمة. الخطر الفعلي هو المعاملات الناقصة.
- لا دعم للجمع، و37 استدعاءً من نوع `.replace("{")` موزعة على نحو 13 ملفًا.
- العناصر النائبة المستخدمة: `{n} {symbol} {email} {qty} {price} {date} {total} {filled} {amount} {w} {company} {balance} {l} {f}`.
- لا توجد مساحات أسماء من نوع `shariah.*` أو `ledger.*`. المعتمد مفاتيح مسطحة ببادئات.

### المُنسِّقات
- المواقع الستة في الخارطة صحيحة، ويضاف إليها موقع سابع هو `src/components/ui/chart.tsx:225`.
- عدد مستوردي `@/lib/format` أربعة فقط، لا 15.
- `localeTag` في `i18n.tsx:144` يعيد `'ar'`، وهو غير مستخدم.
- توجد استدعاءات `Intl` إضافية في `market-data.tsx:148,209` و`candlestick-chart.tsx:62` و`format.ts:31-51` و`account/dates.ts:19,27`.

### الملفات الكبيرة
| الملف | عدد الأسطر |
|---|---|
| `admin.investors.tsx` | 1083 |
| `company.settings.tsx` | 673 |
| `access-requests.tsx` | 663 |

`admin.investors.tsx` يحوي أربعة مكونات `LiveRegion`، لا واحدًا.

### المراقبة
- لا يوجد request id ولا scrubbing.
- أخطاء خام تُسجَّل في `server.ts:33,43,64,87` و`start.ts:19` و`errors.server.ts:23`.
- لا توجد نقطة `/api/public/health`.
- الرفع يمر بـ base64 عبر server fn. توجد قائمة MIME مسموحة (`documents.functions.ts:57`)، لكن لا sha256 ولا فحص magic bytes.
- PITR غير موثَّق.

### الوثائق
- قاموس `docs/interface-development-audit.ar.md` فيه 12 صفًا.
- فُحصت عينة من 15 مرجعًا من الخارطة، وكلها صحيحة. السطر 198 يصف منح الأعمدة بأنه «غير مُتحقق منه» وهذا مؤكد، أما السطر 73 فلم يُتحقق منه بعد.
- يوجد `roadmap.md` في جذر المستودع، وملفات خطة في `.lovable/plan/`، وكلاهما خارج `docs/`.

---

## 3. مسارات العمل والمهام

### 3.1 سجل الترحيلات وكشف الانحراف (MLD)

| ID | المهمة | الملفات | الاختبار | معيار القبول | الأيام | يعتمد على |
|---|---|---|---|---|---|---|
| MLD-0 | استعلام قراءة فقط عبر Lovable: أعمدة `schema_migrations`، وصلاحية قراءة `postgres` لها، وقائمة النسخ الحية لبناء allow-list، ومقارنة `prosrc` لـ `match_order` بين البيئة الحية و PG16 المحلي | لا ملفات (نتيجة تُرفق في PR) | يدوي | توثيق النتيجة، وقرار: الجدول أم المسار البديل | 0.25 | — |
| MLD-1 | سكربت `manifest`: نسخ من 14 رقمًا، وأسماء تدعم UUID، و`sha256` للملفات، وبصمات `md5(prosrc‖args‖proconfig‖prosecdef)` لقائمة دوال منتقاة | `scripts/db/build-migration-manifest.ts`، `src/lib/ops/migration-manifest.json`، `package.json` (`db:manifest`) | Vitest يتحقق من التفرد والترتيب والتطابق مع القرص في job الـ vitest دون DB. فحص البصمات مع `git diff --exit-code` في job `db-security` على PG16 | التشغيل حتمي، ويفشل CI إن لم يُعَد توليد الـ manifest | 1.5 | MLD-0 |
| MLD-2 | migration `20261201000000_migration_ledger.sql`: الدالة `applied_migrations()` تعيد `version, name` فقط وصفرًا من الصفوف إن غاب الجدول، والدالة `function_fingerprints(text[])`. كلتاهما `STABLE SECURITY DEFINER` مع `search_path` ثابت، و`REVOKE` من `PUBLIC/anon/authenticated`، و`GRANT` لـ `service_role` | الملف الجديد، `tests/bootstrap.sql` (stub)، `run.sh` (يُدرج النسخة بعد كل ملف)، `extra/a_migration_ledger.sh`، وإدخال في تدقيق دوال DEFINER في `security.sh` | `anon/authenticated` يُرفضان. صف لكل ملف. بصمة `match_order` = قيمة الـ manifest. لا يُعاد عمود `statements`. اختبارات مرنة مع الـ stub | `run.sh` أخضر، وبعد التطبيق تطابق القائمة الحية المستودع | 1.5 | MLD-0 (ويُدمج مع MLD-1 في دفعة واحدة) |
| MLD-3 | `diffDrift` نقية ضمن `drift.server.ts`. **أي** خطأ RPC (`PGRST202` أو `42P01` أو رفض صلاحية أو غيرها) يتحول إلى `drift.unavailable` بمستوى warn. عدم تطابق البصمة warn لا fail حتى يؤكد MLD-0 تطابق `prosrc`. الـ manifest يُستورد من هذا الملف وحده. استدعاءات `as never` مؤقتة | `src/lib/ops/drift.server.ts`(+test)، `health.functions.ts` | حالات: متزامن، معلّق، غير معروف، عدم تطابق، RPC غائب | الصفحة لا ترمي استثناءً قبل التطبيق | 1.5 | MLD-1، MLD-2 (الملف لا التطبيق) |
| MLD-4 | قسم «انحراف المخطط» في `/admin/health`: أسماء الملفات المعلّقة، وبادئات hash بالاتجاه LTR داخل `bdi`، ومفاتيح `u_hcDrift*` بالعربية والإنجليزية. عبارة الواجهة: «ترحيلات غير مطبقة» | `admin.health.tsx`، قواميس i18n | `tsc` (المفاتيح مُنمَّطة في القاموسين)، واختبار تكافؤ i18n عند توفره بعد I18N-1 | المشرف يرى الانحراف، وغير المشرف يحصل على `FORBIDDEN` | 1 | MLD-3 |
| MLD-5 | توثيق: استبدال القاعدة 4، وقاعدة الأسماء من 14 رقمًا، وإعادة توليد الـ manifest، وتجديد `types.ts` عبر Lovable بعد التطبيق ثم إزالة `as never`. إن اعتُمد المسار البديل `schema_migrations_applied` تُحدَّث قاعدة التأليف في `AGENTS.md` | `docs/database-migrations.md`، `AGENTS.md`، `roadmap-v2.md` | — | الوثائق تطابق السلوك | 0.5 | MLD-2، MLD-3 |
| MLD-6 (اختيارية) | `CREATE OR REPLACE integrity_report` مع فحص `functions_present`. الأمر يحفظ المنح، لكن يُعاد تنفيذ `REVOKE/GRANT` احتياطًا، ولا يتغير شكل `RETURNS TABLE` | `20261202000000_integrity_report_drift.sql`، `d_market_integrity.sh` (`I_KEYS`) | `d_market_integrity.sh` | المفتاح الجديد يظهر والفحوص القديمة لم تتغير | 0.5 | تطبيق MLD-2 حيًّا |

### 3.2 بوابات CI

| ID | المهمة | الملفات | الاختبار | معيار القبول | الأيام | يعتمد على |
|---|---|---|---|---|---|---|
| CI-0 | تثبيت الإصدارات: `bun-version` وPlaywright (pip) في `ci.yml` و`a11y.yml` | `.github/workflows/ci.yml`، `a11y.yml` | تشغيل `workflow_dispatch` | لا إصدارات عائمة | 0.25 | — |
| CI-1 | جرد أخطاء ESLint (دون prettier)، مع العدّ لكل قاعدة وكل ملف | — (المرفق في issue) | — | الجرد مسجَّل | 0.5 | — |
| CI-2 | تصفير الأخطاء. تجاهل غير مشروط لـ `src/routeTree.gen.ts`، ولـ `e2e/**` و`supabase/**` عند الحاجة. `--fix` لقواعد مستوى error فقط، في commits صغيرة لكل مجلد. لا تعطيل عام لأي قاعدة. يُضاف assertion في `eslint.a11y.config.js` يتحقق من وجود قواعد `jsx-a11y` في الكائن المستخرج | `eslint.config.js`، `eslint.a11y.config.js`، `src/**` | `tsc` و`vitest` و`build` و a11y | `eslint . --rule 'prettier/prettier: off' --max-warnings=N` بكود خروج 0 | 2 | CI-1 |
| CI-3 | job مستقل باسم `lint`. يُعاد تعريف `lint` الحالي، أو يُوثَّق سبب وجود `lint:ci` بجانبه. **حاجب على pull_request فقط**، وعلى push إلى main للتقرير دون حجب. يُعاد قياس baseline التحذيرات قبل التفعيل مباشرة. لا branch protection قبل جواب المالك | `ci.yml`، `package.json` | PR بخطأ متعمَّد | الـ PR يفشل عند وجود خطأ جديد، وmain لا يُحجب | 0.5 | CI-2 |
| CI-4 | تشغيل a11y ليلي (`cron '17 2 * * *'`)، `timeout-minutes: 25`، `retention-days: 14`، وفتح issue عند الفشل. تحديث تعليق الرأس. يُعيَّن مالك للفرز قبل التفعيل. ملاحظة: GitHub يعطّل الجدولة بعد 60 يومًا من الخمول | `a11y.yml` | `workflow_dispatch` على main | تشغيل ليلي مرئي | 0.5 | CI-0 |
| CI-5a | قراءة سياسات RLS الفعلية لـ `positions` و`shariah_decisions` وبقية الجداول الست، وتحديد السلوك المقصود | — (المرفق في الخطة) | — | قرار لكل جدول، وأي قراءة مفاجئة تُسجَّل كنتيجة للمرحلة 1 | 0.25 | — |
| CI-5 | نقل الاختبار إلى `extra/t_cross_tenant.sh`. B→A لـ select/update/delete على 6 جداول، ثم A→B، ثم anon. البيانات برموز ومستخدمين فريدين، وتُحذف في النهاية حتى لا تتأثر مجاميع `z_final_low_fixes.sh`. الملف القديم يبقى كـ staging smoke | `supabase/tests/extra/t_cross_tenant.sh`، `rls-cross-tenant.test.ts` (تعليق) | `run.sh`، وتجربة تخفيف سياسة في DB مؤقتة يجب أن تفشل | 18 فحصًا على الأقل خضراء، وبلا أثر على المجاميع | 1.5 | CI-5a |
| CI-6 | وثيقة البوابات: ما الذي يحجب ماذا، وكيف يُشغَّل محليًا. التنبيه إلى أن `db-security` يثبت حالة المستودع لا الحالة الحية | `docs/ci-gates.md`، `docs/database-migrations.md` | — | مرتبطة من الخارطة | 0.25 | CI-3، CI-4، CI-5 |

### 3.3 مصادر الحقيقة الموحدة (SS)

| ID | المهمة | الملفات | الاختبار | معيار القبول | الأيام | يعتمد على |
|---|---|---|---|---|---|---|
| SS-1 | `drizzle/`: يُعتمد الحارس افتراضيًا. `drizzle/README.md` ينص على أنه ليس مصدر ترحيلات، وفحص CI يتأكد أن كل ملف فيه مطابق بايتيًا لملف في `supabase/migrations`. الحذف لا يتم إلا بعد تأكيد مالك Lovable، وبعد فحص lockfiles وسكربتات `db:*` | `drizzle/README.md`، `scripts/check-drizzle-mirror.mjs`، `docs/database-migrations.md`، `AGENTS.md` | السكربت، و`build` | الحارس أخضر، ولا استيراد لـ drizzle في `src` | 0.5 | — |
| SS-2 | `src/lib/tenants/roles.ts`: `APP_ROLES` و`COMPANY_ROLES` و`INVITABLE_COMPANY_ROLES` ومخططات zod، مشتقة ومتحقق منها مقابل `Constants.public.Enums`. إعادة تصدير في `roles.functions.ts`. استبدال كل مصفوفات `z.enum` والـ unions المضمّنة. لا أدوار جديدة | الملفات المذكورة في §2 | `roles.test.ts` للتكافؤ مع `Constants`، وحارس grep، و`tsc` | تعريف واحد لكل enum | 1 | — |
| SS-3 | تكافؤ الأدوار مع DB عبر `enum_range` | `extra/s_single_sources.sh` | `test:db` | يفشل عند أي انحراف | 0.5 | SS-2 |
| SS-4a | استعلام حي: صفوف `asset_class` خارج القائمة، والتعريف الحي للدالتين عبر `pg_get_functiondef` | — | — | النتيجة مسجَّلة | 0.25 | — |
| SS-4 | `20261201000100_asset_classes_reference.sql`: جدول `asset_classes` مع RLS قراءة فقط، و`REVOKE insert/update/delete` من `anon/authenticated`. `CREATE OR REPLACE` للدالتين بنسخ حرفي من `20261008030000` مع الإبقاء على `SECURITY DEFINER` و`search_path` والمنح وقائمة السماح `fixer_execute_allowlist`، وتبديل `NOT IN` إلى `NOT EXISTS`. لا VALIDATE ولا إسقاط CHECK في هذا الملف، بل في migration لاحقة بعد نجاح VALIDATE حيًّا. بعد التطبيق يُجدَّد `types.ts` عبر Lovable دون تحرير يدوي | الملف الجديد، تعليق `asset-classes.ts`، الوثائق | إدراج `'bond'` يُرفض، والتكافؤ مع `ASSET_CLASSES` | تكافؤ أخضر حيًّا | 1.5 | SS-4a، MLD-2 (للترتيب) |
| SS-5 | تكافؤ TS: كل فئة لها label وi18n بالعربية والإنجليزية وإدخال في `offering-schema`، وحارس grep. نصف DB بفرعين: قبل وجود الجدول عبر `pg_get_constraintdef`، وبعده عبر الجدول | `asset-classes.test.ts`، `s_single_sources.sh` | `npm test`، `test:db` | إضافة فئة في TS فقط يفشل برسالة واضحة | 0.5 | نصف TS بلا اعتماد، ونصف DB على SS-4 |

### 3.4 بنية i18n

| ID | المهمة | الملفات | الاختبار | معيار القبول | الأيام | يعتمد على |
|---|---|---|---|---|---|---|
| I18N-2 | `formatMessage`: صيغة ICU مصغّرة (`{x}`، `plural` مع `=0`، و`select`، و`#`) بأرقام لاتينية (`ar-u-nu-latn`)، دون اعتماديات، مع cache | `src/lib/i18n/format-message.ts`(+test) | حالات العربية 0/1/2/3/11/100/101، والإنجليزية، والقالب التالف | كل فئات CLDR صحيحة | 1 | — |
| I18N-1 | اختبار التكافؤ: المفاتيح، ولا قيم فارغة، وتطابق AR/EN فقط بقائمة سماح، وتطابق العناصر النائبة، وتحليل ICU لكل قيمة، ووجود كتابة عربية مع قائمة سماح بعد تدقيق القيم اللاتينية المشروعة. القائمة تُبذر في **نفس** commit الاختبار | `src/lib/i18n/parity.test.ts`، `identical-allowlist.ts` | اختبار ذاتي سلبي | أخضر على القواميس الحالية | 0.5 | I18N-2 |
| I18N-3 | `t(k, params?)` متوافق خلفيًا. الوضع الصارم فقط عبر `VITE_I18N_STRICT`، المفعَّل في CI والتطوير المحلي، **لا** عبر `import.meta.env.DEV` لأن معاينة Lovable بناء dev. لا رمي استثناءات أثناء تحميل قاموس EN، ولا أثناء SSR. في prod يُسجَّل المفتاح مرة واحدة دون قيم المعاملات | `src/lib/i18n.tsx`، `translate.ts`(+test) | رمي في الوضع الصارم، سجل واحد في prod، عدم تسجيل `{email}` | الصفحات تعرض كما كانت | 0.5 | I18N-2 |
| I18N-4 | ترحيل الاستدعاءات الـ37 في نحو 13 ملفًا (`order-outcome.ts`، `invite.$token.tsx`، `access-requests.tsx`، `portfolio*.tsx`، `admin.investors.tsx`، `shariah.review.tsx`، `invitations.tsx`، `admin.submissions.tsx`، `auth_.update-password.tsx`، `market-data.tsx`، `trade.$symbol.tsx`). يُحوَّل كل مفتاح إلى ICU مع **كل** استدعاءاته معًا، وفي commit لكل ملف | الملفات المذكورة والقواميس | التكافؤ، وvitest | `grep '\.replace("{'` على نتائج `t()` يعيد صفرًا | 1.5 | I18N-1، I18N-3 |
| I18N-5 | توثيق: البادئات المسطحة (`shariah_*`، `ledger_*`)، وصيغة ICU، وقائمة السماح، وسياسة المفاتيح الناقصة، وتصحيح الخارطة | `docs/interface-development-audit.ar.md`، `roadmap-v2.md` | — | مطابق للكود | 0.25 | I18N-3 |

### 3.5 المُنسِّقات (F)

| ID | المهمة | الملفات | الاختبار | معيار القبول | الأيام | يعتمد على |
|---|---|---|---|---|---|---|
| F1 | تحويل `src/lib/format.ts` إلى `src/lib/format/index.ts` (barrel واحد، بلا ازدواج)، مع `date.ts` (`ar-u-nu-latn-ca-gregory`، `Asia/Riyadh`، و`formatHijri` اختيارية) و`money.ts` (`formatMoneyMinor` بحساب BigInt أو نصي) و`number.ts`. كل استدعاءات `Intl` من `format.ts` و`account/dates.ts` تنتقل إلى داخل المجلد. حذف `localeTag` | `src/lib/format/**`، `account/dates.ts`، `i18n.tsx` | لا أرقام `[٠-٩]`، حدّ منتصف الليل بتوقيت الرياض، `9007199254740993n` دقيق، `format.test.ts` أخضر، فحص ICU كامل في Node | مسار استيراد واحد هو `@/lib/format` | 1.5 | — |
| F2 | إصلاح المواقع السبعة. `calendar.tsx:157` يصبح ISO. `invitation.tsx` يأخذ الرياض صراحة. `chart.tsx:225` يستخدم `formatNumber`. تُحدَّث اختبارات e2e/a11y التي تعتمد نص التاريخ | الملفات السبعة | اختبار البريد بالعربية | `rg 'toLocale(Date\|Time)?String' src` يعيد صفرًا | 0.5 | F1 |
| F3 | توحيد التكرارات: `market-data.tsx:91-148`، `:148 fmt`، `:209`، `legal-page.tsx:30`، `shariah.tsx:198`، `num.tsx:30`، `admin.ops*.tsx` (`formatDurationMs`). استثناءات موثقة بـ `eslint-disable` لكل من `candlestick-chart.tsx:54,62`، `market-panels.tsx:114`، `market-data.tsx:130,199`. التنسيق مع LFS على `market-data.tsx` | الملفات المذكورة | تطابق مخرجات قبل/بعد لنقاط زمنية ثابتة | `Intl` فقط داخل `src/lib/format/**` أو في الأسطر المستثناة | 1 | F1 |
| F4 | حظر `toLocale*` و`new Intl.(DateTimeFormat\|NumberFormat)` داخل مصفوفة `no-restricted-syntax` **نفسها**، عبر ثابت مشترك لمحددات a11y، مع override لـ `src/lib/format/**`. إضافة قاعدة «استخدم `@/lib/format`» إلى `AGENTS.md` ومعرفة مشروع Lovable ضمن المهمة | `eslint.config.js`، `AGENTS.md`، `docs/interface-development-audit.ar.md` | fixture: ملف بـ `x.toLocaleDateString()` يفشل | lint نظيف على main | 0.5 | F2، F3، CI-2 |

### 3.6 تفكيك الملفات الكبيرة (LFS)

| ID | المهمة | الملفات | الاختبار | معيار القبول | الأيام | يعتمد على |
|---|---|---|---|---|---|---|
| LFS-0 | خط أساس: e2e و a11y، وقائمة تفاعلات مغطاة لكل صفحة، وقائمة يدوية لغير المغطى (إعادة إرسال `RecentDecisions`، و`BRAND_CAP`). جرد كل ملفات `src/routes` فوق 400 و600 سطر | `e2e/tests/*`، `tests/a11y/pages.py` | e2e أخضر | خط أساس موثق | 1 | — |
| LFS-1 | استخراج الدوال المساعدة حرفيًا (`EMAIL_RE`، `validateAmount`، `SYMBOL_RE`، `slugify`، `KIND_LABEL`، `SOURCE_KEY`) بعد تسجيل grep يؤكد عدم وجود مستهلكين آخرين | `src/lib/validation/admin-inputs.ts`، `src/lib/tenants/slugify.ts`، `src/components/admin-investors/labels.ts` (+tests) | vitest، مع التأكد من أن خطوة `npx vitest run` في `ci.yml` تلتقط الاختبارات الجديدة | لا تغيير سلوك | 0.5 | LFS-0 |
| LFS-2 | تفكيك `admin.investors.tsx` بالحدود الرمزية لا بأرقام الأسطر. `ReferencePriceCard` و`InstrumentListingCard` إلى `market-ops/`، والبقية إلى `admin-investors/`. **كل مكوّن يحتفظ بـ `LiveRegion` الخاص به** (أربعة). الـ hooks تُستدعى داخل أبناء لا يُركَّبون إلا بعد بوابة الدور | انظر الخطة الفرعية | diff لمفاتيح `t()` و`queryKey` و`invalidate`، وe2e، و`git diff routeTree.gen.ts` فارغ | المسار نحو 150 سطرًا أو أقل، ولا ملف جديد فوق نحو 250 | 2 | LFS-1 |
| LFS-3 | `company.settings.tsx`: ثلاثة hooks هي `useCompanyList` و`useCompanyDetails` و`useCompanyInvitations`، والأقسام. تجميد الملف في Lovable أثناء العمل | `src/components/company-settings/*` | e2e، diff المفاتيح | المسار 150 سطرًا أو أقل، والتدفقات بالعربية والإنجليزية تعمل | 1.5 | LFS-2 (دمج متسلسل) |
| LFS-4 | `access-requests.tsx`: `RequestCard` و`RecentDecisions` و`useAccessRequestActions`، والحالة مفهرسة بمعرّف الصف | `src/components/access-requests/*` | e2e، diff المفاتيح | المسار 200 سطر أو أقل | 1 | LFS-3 (دمج متسلسل) |
| LFS-5 | `scripts/check-file-size.mjs` في `ci.yml`: **تحذير فقط** مع allowlist من جرد LFS-0. الحجب فوق 600 سطر في خطوة لاحقة | السكربت، `ci.yml`، `package.json` | خفض الحد مؤقتًا | العدد يظهر في تقرير CI | 0.5 | LFS-2..4 |

قاعدة الـ commits: كل commit يُدفع إلى الفرع المتزامن يجب أن يجتاز `tsc` و`build`. يُسمح بالـ squash محليًا قبل الدفع فقط.

### 3.7 المراقبة والتشغيل (OBS)

| ID | المهمة | الملفات | الاختبار | معيار القبول | الأيام | يعتمد على |
|---|---|---|---|---|---|---|
| OBS-0 | spike لنصف يوم: دعم `AsyncLocalStorage` على هدف النشر (`nodejs_compat` في Workers؟) | — | — | قرار ALS أو الحل البديل بالـ header | 0.5 | — |
| OBS-1 | logger بصيغة JSON مع `request_id`. التحقق من `x-request-id` الوارد و`cf-ray` بالتعبير `/^[A-Za-z0-9-]{8,64}$/`، وإلا `randomUUID`. صدى `X-Request-Id` بعد التحقق فقط. استبدال كل التسجيل الخام في `server.ts:33,43,64,87` و`start.ts:19` و`errors.server.ts:23` | `logger.server.ts`، `request-context.server.ts`، `server.ts`، `start.ts`، `errors.server.ts` | id يُولَّد أو يُحفظ أو يُرفض، والـ header موجود | لا كائنات Error خام في السجلات | 2 | OBS-0 |
| OBS-2 | `scrub()` لبيانات PII السعودية (البريد، الهوية والإقامة، IBAN، `+966`، JWT، المفاتيح). متتبّع أخطاء محايد تجاه المزوّد، و`fetch` فقط عند وجود DSN. مسار تقارير العميل محدود الحجم ومحدود المعدل لكل IP | `scrub.ts`(+test)، `error-tracker.*.ts`، `error-capture.ts` | جدول أنماط، والـ spy لا يرى بيانات غير منقّحة | التطبيق يعمل دون DSN | 2.5 | OBS-1 |
| OBS-3 | `GET /api/public/health`: liveness تعيد `{status,time,version}`، و`?ready=1` تنفّذ استعلامًا ثابتًا بمهلة 1.5 ثانية وتعيد 200 أو 503. لا تفاصيل، و`no-store`، وrate-limit يفشل مغلقًا. مستثناة من بوابة `service-unavailable.ts` ومن فحوص origin | `src/routes/api/public/health.ts`(+test)، `service-unavailable.ts`، `docs/api-public.md` | 200 و503 و429، والجسم خالٍ من تفاصيل DB | موثَّقة | 1 | OBS-1 |
| OBS-4 | PITR والنسخ الاحتياطي: دليل الحالة، وأهداف RPO/RTO، وإجراء الاستعادة، وبعد الاستعادة تشغيل `integrity_report` وفحص الانحراف، وتمرين واحد | `docs/ops/backup-recovery.md` و`.ar.md`، `docs/launch/LAUNCH_REQUIREMENTS.en.md` | تمرين يدوي | توقيع المالك | 1 | MLD-3 |
| OBS-5 | `20261201000200_submission_documents_sha256.sql`: عمودا `sha256` (مع CHECK للست عشري) و`verified_mime`، وكلاهما nullable. `types.ts` يُجدَّد عبر Lovable بعد التطبيق، لا بالتحرير اليدوي قبله | الملف الجديد | SQL: ست عشري خاطئ يُرفض، وNULL مقبول | مطبَّقة حيًّا | 0.5 | SS-4 (للترتيب) |
| OBS-6 | حساب sha256 وفحص magic bytes في المسار الحالي، وفحص طول base64 قبل `atob`. **كتابة العمود خلف feature flag يبقى مطفأً حتى يتأكد تطبيق OBS-5**. واجهة تعرض hash مختصرًا بالاتجاه LTR، ومفتاح `FILE_TYPE_MISMATCH` بالعربية والإنجليزية | `documents.functions.ts`، `file-sniff.ts`، `submission-documents.tsx` (+test) | hash معروف، MIME مزيف يُرفض | الصفوف الجديدة تحمل sha256 صحيحًا | 1.5 | OBS-5 (ملفًا)، والعَلَم يُفعَّل بعد التطبيق |
| OBS-7 | (بداية) الرفع الموقَّع المباشر مع finalize على الخادم. يسبقه فحص سياسات `storage.objects` في `20260926101500`، وتصميم تنظيف الكائنات اليتيمة. مسار base64 يبقى خلف عَلَم | `documents.functions.ts`، `submission-documents.tsx` | mocks للتخزين | ملف PDF بحجم 10 MB يُرفع دون base64 | 2.5 | OBS-6 |

### 3.8 القاموس وإعادة التحقق من المراجع (G/R)

| ID | المهمة | الملفات | الاختبار | معيار القبول | الأيام | يعتمد على |
|---|---|---|---|---|---|---|
| G0 | **طلب المستخدم: نقل الملفات إلى `docs`**. تُحفظ هذه الخطة في `docs/internal-ipo/phase-0-plan.md`. جرد الملفات خارج `docs/`: `roadmap.md` في الجذر، وملفات `.lovable/plan/*`. **لا يُنقل `.lovable/`** لأنه ملك Lovable. نقل `roadmap.md` بـ `git mv` يحتاج قرار المالك، والبديل الإبقاء عليه مع رابط إلى `docs/internal-ipo` | `docs/internal-ipo/phase-0-plan.md`، `roadmap.md`؟ | الروابط سليمة عبر R1 | كل وثائق التخطيط تحت `docs/` أو مرتبطة منها | 0.25 | — |
| G1 | توسيع القاموس إلى نحو 80 مصطلحًا بالصيغة نفسها: الطرح، والشرعي (يسجّل حكمًا ولا يشهد بالتوافق)، والدفتر والمال (دون إيحاء بحفظ أموال حقيقية أو ترخيص)، والأدوار، والتشغيل. سطر «بانتظار اعتماد المستشار». الإلحاق بالجدول دون إعادة ترتيبه. **لا مفاتيح i18n جديدة في المرحلة 0** | `docs/interface-development-audit.ar.md` | اختبار في `scripts/` أو `tests/docs` (لا في `src/lib/i18n`): 75 صفًا على الأقل، بلا تكرار، وتتضمن fatwa وpurification وpanel وescrow وhold وsettlement | الاختبار أخضر | 1.5 | — |
| R1 | `scripts/verify-doc-refs.mjs` يدعم المراجع داخل backticks وفي النص العربي، والطوابع الزمنية بلا لاحقة، والمرساة `ref(file:line "substring")`. يعمل في `ci.yml` بـ `continue-on-error`، ثم يُقلب إلى حاجب لاحقًا | السكربت، `package.json` (`docs:refs`) | المراجع الـ15 تنجح، والـ fixture الخاطئ يفشل | `npm run docs:refs` بكود خروج 0 | 1 | — |
| R2 | تصحيحات الخارطة: السطر 181 بمسارات كاملة، والسطر 198 (منح الأعمدة)، والسطر 73 بعد التحقق منه، والسطر 162 (`101800`)، والسطر 182 (أعداد الأسطر)، والسطر 188 (اسم الـ migration)، والسطر 31 (1444 تحقق منه). ختم «آخر تحقق» بالـ sha بعد مزامنة Lovable | `roadmap-v2.md` | R1 | لا مؤهلات «غير مُتحقق» لمرجع فُحص | 0.25 | R1 |
| R3 | قائمة تحقق كاملة لكل مراجع الخارطة (آخر تعريف لكل دالة، وآخر migration، ووجود المسارات)، تُعاد عند الخروج من كل مرحلة | `roadmap-v2.md`، `areas-verified-v1.json` | سكربت ومرفق | نسبة دقة مسجلة | 0.75 | R1 |

---

## 4. ترتيب التنفيذ وتسلسل الدفعات

القاعدة: كل PR يُدمج والفرع أخضر. أي كود يقرأ كائنًا جديدًا في DB يجب أن يتحمّل غيابه، أو ينتظر تأكيد التطبيق الحي.

| الدفعة | المحتوى | تطبيق Lovable؟ | ملاحظات الترتيب |
|---|---|---|---|
| B0 (اليوم 1-2) | MLD-0، SS-4a، CI-5a، CI-1، LFS-0، OBS-0، G0، استعلام PITR | لا (استعلامات قراءة فقط) | تحسم الأسئلة قبل كتابة SQL |
| B1 | CI-0، R1 ثم R2، I18N-2، F1، SS-2، SS-1 (حارس)، LFS-1 | لا | تغييرات إضافية آمنة. R2 يُدمج بعد R1 |
| B2 | MLD-1 + MLD-2 + إدخال `security.sh` في PR واحد | **نعم: `20261201000000`** | يُدمج ثم يُطبَّق في Lovable، ثم يُتحقق من `applied_migrations()` |
| B3 | MLD-3، MLD-4، MLD-5 | لا، لكن ينتظر تأكيد B2 لإزالة `as never` بعد تجديد `types.ts` | يتحول إلى warn قبل التطبيق |
| B4 | SS-4 + SS-3 + SS-5 | **نعم: `20261201000100`**، بعد B2 | لا كود يستدعي الجدول. فحص DB في SS-5 بفرعين |
| B5 | OBS-5 | **نعم: `20261201000200`**، بعد B4 | يُطبَّق ثم يُجدَّد `types.ts` |
| B6 | I18N-1، I18N-3، ثم I18N-4 (PR لكل ملف)، I18N-5 | لا | قائمة السماح في commit الاختبار نفسه |
| B7 | F2، F3 | لا | تنسيق `market-data.tsx` مع LFS |
| B8 | CI-2 (commits صغيرة في نافذة هادئة)، ثم إعادة قياس baseline، ثم CI-3 (حاجب على PR فقط)، ثم F4 | لا | F4 بعد خلو الشجرة من الاستخدامات غير المستثناة |
| B9 | LFS-2 ثم LFS-3 ثم LFS-4 (متسلسلة)، ثم LFS-5 (تحذير) | لا | تجميد الملفات في Lovable أثناء العمل |
| B10 | CI-5، CI-4، CI-6 | لا | يُعيَّن مالك فرز التشغيل الليلي قبل تفعيله |
| B11 | OBS-1، ثم OBS-2، ثم OBS-3، ثم OBS-6 (بعَلَم مطفأ يُفعَّل بعد تأكيد B5)، ثم OBS-7، ثم OBS-4 | لا | OBS-6 لا يكتب العمود قبل تأكيد التطبيق. OBS-4 بعد B3 |
| B12 | G1، R3، وMLD-6 اختياريًا (**تطبيق: `20261202000000`**) | MLD-6 فقط | الإغلاق |

المسارات المتوازية: B6 وB7 وB11 وB12 (G1) يمكن أن تسير بالتوازي مع B2 إلى B5. B8 وB9 يُفضَّل تسلسلهما لتقليل التعارض مع Lovable.

---

## 5. فريق الوكلاء والبوابات لكل دفعة

**الأدوار:**
- **المحلل (analyst):** يتحقق من الوضع الحالي والأسطر، ويُجري الاستعلامات الحية للقراءة فقط.
- **الكود (code):** ينفّذ.
- **التقني (technical):** يراجع SQL والمنح والترتيب وتوافق Lovable.
- **UX:** يراجع العربية والإنجليزية وRTL و`bdi` وعدم تحريك الأرقام.
- **QA والأمن (QA/security):** يراجع الاختبارات السلبية وRLS وPII.
- **المُدمِج (integrator):** يرتّب PR ويتأكد من خضرة الفرع وتطبيق Lovable.
- **المُحقِّق (verifier):** يعيد التحقق بشكل مستقل قبل الدمج.

| الدفعة | الأدوار الإلزامية | بوابة الخروج |
|---|---|---|
| B0 | المحلل، التقني | نتائج الاستعلامات مرفقة، والأسئلة المفتوحة محدَّثة |
| B1 | الكود، UX (F1)، QA، المُحقِّق | `tsc` و`vitest` و`build` خضراء، ولا تغيير مرئي |
| B2 | المحلل، الكود، التقني، QA/الأمن، المُدمِج، المُحقِّق | `run.sh` أخضر. رفض `anon/authenticated` مُختبر. التطبيق في Lovable حرفيًا. `applied_migrations()` مطابقة |
| B3 | الكود، UX، QA، المُحقِّق | الصفحة لا ترمي استثناءً قبل التطبيق أو بعده. المفاتيح الجديدة موجودة في القاموسين (`tsc`) |
| B4 | المحلل (التعريف الحي)، الكود، التقني، الأمن، المُدمِج، المُحقِّق | diff حرفي مع `pg_get_functiondef` الحي. جدول قراءة فقط. تطبيق وتجديد `types.ts` |
| B5 | التقني، المُدمِج، المُحقِّق | تأكيد التطبيق قبل تفعيل عَلَم OBS-6 |
| B6 | الكود، UX، QA (عدم تسجيل PII)، المُحقِّق | التكافؤ أخضر، ومعاينة Lovable لا تنكسر |
| B7 | الكود، UX، المُحقِّق | لا أرقام هندية، والرياض والميلادي صحيحان |
| B8 | الكود، التقني، المُدمِج، المُحقِّق | main لا يُحجب، وPR يُحجب، وقواعد a11y باقية |
| B9 | الكود، UX، QA/الأمن (بوابة الدور)، المُدمِج، المُحقِّق | diff المفاتيح وqueryKeys صفر، و`routeTree.gen.ts` لم يتغير، وe2e أخضر |
| B10 | الكود، الأمن، المُحقِّق | 18 فحصًا أو أكثر، وتجربة الكسر تفشل، والمجاميع لم تتأثر |
| B11 | الكود، التقني، الأمن، UX، المُدمِج، المُحقِّق | لا PII في السجلات، و`health` لا تسرّب، والعَلَم مطفأ حتى التأكيد |
| B12 | المحلل، UX، المُحقِّق | القاموس مُختبر ومعلَّم «بانتظار الاعتماد» |

---

## 6. معايير الخروج من المرحلة 0

- [ ] الملفات `20261201000000` و`000100` و`000200` مطبقة حيًّا بالترتيب، و`/admin/health` يُظهر صفر انحراف.
- [ ] الـ manifest يُولَّد حتميًا، وCI يفشل عند عدم تحديثه.
- [ ] `src/integrations/supabase/types.ts` مُجدَّد عبر Lovable، ولا توجد `as never` للدوال الجديدة.
- [ ] تطابق `prosrc` بين البيئة الحية وPG16 مؤكَّد، أو عدم التطابق يبقى warn مع قرار موثَّق.
- [ ] ESLint بلا أخطاء، وحاجب على PR. إصدارات CI مثبَّتة. a11y يعمل ليليًا ويُفرز.
- [ ] `t_cross_tenant.sh` يعمل في `db-security` بـ 18 فحصًا أو أكثر، ونتائج RLS المفاجئة مسجلة للمرحلة 1.
- [ ] تعريف واحد للأدوار مع تكافؤ TS/DB. جدول `asset_classes` مع تكافؤ. `drizzle/` محروس أو محذوف بموافقة.
- [ ] `formatMessage` واختبار تكافؤ i18n أخضران. صفر استدعاءات `.replace("{")`. الوضع الصارم عبر العَلَم فقط.
- [ ] صفر `toLocale*` في `src`، و`Intl` محصور في `src/lib/format/**` أو في الاستثناءات الموثقة، وقاعدة lint حاجبة.
- [ ] الملفات الثلاثة تحت حدودها، والسلوك مطابق، وحارس الحجم يحذّر.
- [ ] `X-Request-Id` على كل استجابة. لا أخطاء خام أو PII في السجلات. `/api/public/health` موثَّقة.
- [ ] الوثيقة `backup-recovery` بالعربية والإنجليزية موقَّعة، مع تمرين استعادة واحد.
- [ ] sha256 يُحفظ للرفع الجديد (العَلَم مفعَّل بعد التطبيق).
- [ ] القاموس يضم نحو 80 مصطلحًا، معلَّمًا «بانتظار الاعتماد». `docs:refs` بكود خروج 0. الخارطة مصحَّحة ومختومة بالـ sha.
- [ ] هذه الخطة محفوظة في `docs/internal-ipo/phase-0-plan.md`، وكل وثائق التخطيط تحت `docs/` أو مرتبطة منها.

---

## 7. المخاطر

| الخطر | الأثر | التخفيف |
|---|---|---|
| غياب صلاحية `postgres` لقراءة `supabase_migrations` | فشل MLD-2 | MLD-0 أولًا. البديل جدول ذاتي الإدراج، مع تحديث قاعدة التأليف في `AGENTS.md` |
| `prosrc` الحي يختلف (أسطر جديدة أو تطبيع) | إنذارات انحراف كاذبة | مستوى warn حتى المقارنة |
| دمج كود يستدعي كائنًا غير مطبق | كسر الإنتاج عبر المزامنة | كل خطأ RPC يتحول إلى warn، وعَلَم لـ OBS-6 |
| نسخ أجسام دوال قديمة في SS-4 | إرجاع إصلاحات سابقة | نسخ من `pg_get_functiondef` الحي، ومراجعة diff |
| `VALIDATE` يفشل بسبب صفوف قديمة | تعطل الـ migration | فصل VALIDATE في ملف لاحق بعد فحص البيانات |
| Lovable يدفع مباشرة إلى main | main أحمر بعد البوابات | الحجب على PR فقط، وقواعد في `AGENTS.md` ومعرفة Lovable |
| branch protection يرفض دفعات Lovable | كسر المزامنة | لا تفعيل قبل جواب المالك |
| `eslint --fix` الجماعي وتفكيك الملفات | تعارضات مع Lovable | commits صغيرة، ونوافذ هادئة، وتجميد الملفات، ولا rebase |
| وضع i18n الصارم يكسر معاينة Lovable أو SSR | صفحات معطلة | عَلَم `VITE_I18N_STRICT` فقط، وتسجيل لا رمي في prod |
| بيانات اختبار cross-tenant تفسد مجاميع `z_` | فشل CI | رموز فريدة وتنظيف |
| `AsyncLocalStorage` غير مدعوم | OBS-1 يتأخر | spike في OBS-0، وبديل عبر header |
| PITR غير متاح على Lovable Cloud | RPO ضعيف | توثيق النسخ اليومي والتصعيد |
| نقل `roadmap.md` أو `.lovable/` | إرباك تتبع Lovable | لا نقل لـ `.lovable/`، ونقل `roadmap.md` بقرار المالك فقط |
| مصطلحات شرعية قبل اعتمادها | ادعاء امتثال | تعليم «بانتظار الاعتماد»، ولا مفاتيح UI |
| تكلفة دقائق Actions | ميزانية | تشغيل ليلي واحد، وتجنب التشغيل الثقيل على push |

---

## 8. أسئلة مفتوحة للمالك

1. **نقل الملفات إلى `docs`:** هل يُنقل `roadmap.md` من الجذر إلى `docs/internal-ipo/` بـ `git mv`، أم يبقى في الجذر كقائمة عمل قصيرة مع رابط؟ وتأكيد أن `.lovable/plan/` يبقى في مكانه.
2. هل يمكن تفعيل branch protection والفحوص المطلوبة على main مع دفع Lovable المباشر؟
3. هل يعيد Lovable توليد `drizzle/`؟ يحسم ذلك الحذف أو الحارس.
4. هل `20261008030000` مطبقة حيًّا؟ وما قائمة النسخ الحية التي تحدد الـ allow-list (تُؤخذ من استعلام حي لا من بادئة تاريخ مفترضة)؟
5. للفئات: جدول مرجعي مع FK، أم الإبقاء على CHECK مع اختبار تكافؤ فقط (أرخص)؟
6. هل `MLD-6` مطلوبة؟ وما الدوال الإضافية التي تُبصَم؟
7. هل `shariah_decisions` و`positions` مقصود أن تكونا مقروءتين عبر الشركات اليوم؟
8. هل يُحذف `rls-cross-tenant.test.ts` بعد النقل، أم يبقى smoke test للـ staging؟
9. هل يُعتمد Prettier لاحقًا، أم يبقى معطلًا في CI بشكل دائم؟
10. هل يُعرض رمز العملة (ر.س / SAR)؟ وهل التاريخ الهجري مطلوب، وأين، وبتقويم أم القرى فقط؟
11. هل يتحول `localeTag` عالميًا إلى أرقام لاتينية؟ الخطة تحذفه وتفرض `ar-u-nu-latn` في المُنسِّق.
12. ما مزوّد تتبّع الأخطاء المقبول وفق PDPL وموقع الاستضافة؟ وما وجهة السجلات في prod؟
13. هل PITR مفعّل على مشروع Lovable Cloud، وما مدة الاحتفاظ؟
14. هل يُضاف jsdom و`@testing-library/react` لاختبارات المكونات، أم يُكتفى بـ Playwright؟ وهل يعمل e2e في CI؟
15. هل ينتقل `InstrumentListingCard` و`ReferencePriceCard` إلى مسار `/admin/market` الآن، أم يُكتفى باستخراجهما؟
16. من يعتمد المصطلحات الشرعية: المستشار القانوني، أم الهيئة الشرعية، أم كلاهما؟ وهل يبقى القاموس داخل وثيقة التدقيق أم في ملف مستقل مرتبط منها؟