# Roadmap v2: reference check

- **Checks:** `docs/internal-ipo/roadmap-v2.md`, which this file does not edit (versioning rule).
- **Plan tasks:** R2 (manual verification) only. R1 (automated checker) is **not done**; see "Deferred". Task IDs are from `docs/internal-ipo/phase-0-plan-v1.md` §3.8.
- **Checked at:** commit `82fc9cc` itself (not the working tree), branch `claude/determined-maxwell-tnmfdi`, on 2026-11-29. Check this again after the next Lovable sync.
- **Method:** each reference was read with `git show 82fc9cc:<path>` piped to `sed -n`, `grep -c` or `wc -l`, and migration paths came from `git ls-tree 82fc9cc`. The working tree has uncommitted edits from other tasks (including `admin.investors.tsx`, `company.settings.tsx` and `access-requests.tsx`), so working-tree values are labelled as such where they differ. `supabase/` has no diff against `82fc9cc`. R1's automated script (`scripts/verify-doc-refs.mjs`, `npm run docs:refs`) is **not** built yet. See "Deferred" below.

Line numbers below mean lines of `roadmap-v2.md`.

## Corrections and confirmations

| Roadmap line | Roadmap says | What the code shows | Status |
|---|---|---|---|
| 31, 73 | About 1,444 AR/EN keys, marked as unverified | At `82fc9cc`, `src/lib/i18n/en.ts` and `src/lib/i18n/ar.ts` each have 1,444 top-level key lines (`grep -cE '^\s+"?[A-Za-z0-9_.]+"?\s*:'`). | **Verified.** Remove the "unverified" label. |
| 73, 198 | `shariah_decisions` is granted at `20260708090828:72`, `20260924100100:72` and `20260925100000:446`. Only the first one was spot-checked. | `20260708090828_5b1a7806-….sql:72` and `20260924100100_lock_down_table_privileges.sql:72` both contain `GRANT SELECT ON public.shariah_decisions TO anon, authenticated;`. In `20260925100000_public_market_data.sql`, line 446 is the **second line** of a column-scoped grant that starts on line 445: `GRANT SELECT (id, symbol, status, reason, created_at, updated_at, effective_at) ON public.shariah_decisions TO anon`. That grant follows `REVOKE ALL … FROM anon` on line 444. | **Verified, with a correction.** The third grant is **column-limited for anon**, not a full re-grant. The reference should read `20260925100000_public_market_data.sql:444-446`. |
| 198 (column grants) | Not listed | There are more grants on `shariah_decisions`: `20260708090828:73` (INSERT, UPDATE to authenticated), `:74` (ALL to service_role), `20260924100100:73-74` (column INSERT/UPDATE of `symbol, status, reason` to authenticated) and `20260926101800_final_low_fixes.sql:32` (`GRANT INSERT (change_reason)` to authenticated). | **Addition.** This is the "101800" item the plan names for line 162: the roadmap leaves out the `20260926101800` column grant. |
| 73 | Function names exist in migrations | Latest definition of each function: `review_submission` is in `20260926101800_final_low_fixes.sql`. `cancel_shariah_blocked_buys` and `shariah_decisions_enforce` are in `20260924100200_trading_engine_hardening.sql`. `current_shariah_status` is in `20260924100700_market_integrity_fixes.sql`. `public_shariah_rulings` is in `20261008030000_offerings_all_classes_and_security_review.sql`. | **Verified** (they exist, and this table gives the latest definition). Call sites were not traced again; that is R3. |
| 181 | `toLocale*` sites, marked "line numbers unverified" | All six sites are correct: `src/routes/_authenticated/company.submissions.tsx:172`, `src/routes/_authenticated/admin.submissions.tsx:227`, `src/components/submission-documents.tsx:158`, `src/lib/email-templates/invitation.tsx:40`, `src/components/ui/calendar.tsx:35` and `src/components/ui/calendar.tsx:157`. | **Verified.** Use these full paths and remove the "unverified" label. Note that `calendar.tsx` is a shadcn primitive, so give it an exemption in the lint rule rather than a rewrite. |
| 182, 847, 939 | `admin.investors.tsx` has 1,083 lines | At `82fc9cc`: `admin.investors.tsx` has **1,083** lines, `company.settings.tsx` has 673 and `access-requests.tsx` has 663 (all under `src/routes/_authenticated/`). Working tree (uncommitted, other tasks; pending): 1,057, 674 and 653, after `admin.investors.tsx` was split into `src/components/admin-investors/`. | **Verified at `82fc9cc`.** The roadmap's 1,083 is correct. Re-measure once the split is committed. |
| 188 | Migration `20261201_000_migration_ledger.sql` | No such file exists. The latest migration is `20261008030000_offerings_all_classes_and_security_review.sql`, and there are 58 files. The proposed name also does not follow the repository's 14-digit `YYYYMMDDHHMMSS_name.sql` pattern. | **Correction:** mark the name as *proposed*, and use a full 14-digit timestamp that sorts after `20261008030000`. |
| 209 | Remove the assistant mount at `market_.$slug.tsx:189` | `src/routes/market_.$slug.tsx:189` contains `<InstrumentAssistant slug={brand.slug} />`, and the import is on line 21. | **Verified.** |
| 533 | Hardcoded URL at `position-notify.server.ts:25` | `src/lib/notifications/position-notify.server.ts:25` contains `viewUrl: input.viewUrl ?? "https://hub.sunkvalue.com/portfolio"`. | **Verified.** |

## Acceptance criteria (R2)

- Every reference checked above now has a verified or corrected value, so no checked reference still needs the "unverified" label. **Met** in this file.
- The "last verified" stamp is set to `82fc9cc`, and every row above was measured with `git show 82fc9cc:<path>`. It should be stamped again after the Lovable sync.

## Deferred

- **R1 (not done; cannot be counted complete).** `scripts/verify-doc-refs.mjs`, the `docs:refs` npm script and the non-blocking CI step are not built yet. The `scripts/` folder does not exist, and Node dependencies cannot be installed in this environment.
- **Applying corrections to the roadmap.** Under the versioning rule, the corrections above go into the next version of the roadmap (`roadmap-v3`, or a v2.1), not into `roadmap-v2.md` itself.
- **R3.** A full checklist of every reference, including call sites.
