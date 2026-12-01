# Internal "Private IPO" Platform: Integrated Production Roadmap (value-trade) — v2

## v2 changes vs v1

1. **Owner decisions #4 (Shariah) and #9 (money) are RESOLVED** (§8). The remaining 18 decisions are renumbered. Old #13 ("fate of simulated cash/positions") is now **#11**, and every reference in the phases now says "decision 11".
2. **Shariah governance is integrated** (source: concepts/shariah-governance-v1.md):
   - **Phase 2:** `institution_shariah_settings` (disabled | optional | mandatory), per-offering `shariah_required` and a single `shariah_gate(brand_id)` that replaces couplings C1–C6. The default institution is backfilled to `mandatory`, so current behavior is preserved.
   - **Phase 6 (DD):** scholar roster, nomination engine, boards and panels, quorum, votes, and versioned insert-only rulings. `review_submission` is split.
   - **Phase 9 (post-issuance):** rescreen job, non-compliance effects and purification.
3. **Cash ledger is integrated** (source: concepts/cash-ledger-v1.md). A new **Phase 5 "Ledger core"** adds the double-entry ledger, `post_journal`, the `cash_balance` projection, holds, PaymentRail with SimulatedRail, `money_mode` (simulated only) and the "Simulated funds / أموال تجريبية" banner. It runs before the offering phase.
   - **Phase 8 (offering):** escrow and allocation legs, plus issuer proceeds, fee and VAT legs. These replace v1's standalone `escrow_ledger`.
   - **Phase 9:** distribution legs.
   - **Phase 10:** delivery-versus-payment (DvP) settlement in transfer windows.
   - **New Phase 12 "Money operations track":** M1 is daily reconciliation, which blocks payouts on a break. M2 is the `money_mode` switch from simulated to live, with a readiness checklist, two admins, a cool-off period and no switch back. M2 is gated on licensed custody.
4. **Phases renumbered.** There are now 14 phases (0–13). v1 Phases 5–11 become 6–11 and 13 (v1 5→6, 6→7, 7→8, 8→9, 9→10, 10→11, 11→13).
5. **Updated sections:**
   - Data model: new ledger and Shariah modules; `escrow_ledger` removed in favour of ledger accounts.
   - Page matrix: Shariah and money pages.
   - Team gates: a Shariah-governance seat and a treasury/finance seat.
   - Risks: licensed custody (CMA/SAMA), scholar conflicts of interest, gate regressions and others.
   - Effort and timeline: MVP ≈ 10–11 months, full scope ≈ 15–17 months, live money not time-boxed.
6. v1's verification caveats are kept unchanged. The new migration anchors were spot-checked against the repo (see §3, "Migration ordering notes").

## 1. Executive summary

**Current maturity.** The codebase is a well-hardened **public, continuous-market simulator**:
- 58 migrations, with SECURITY DEFINER RPCs on execute allowlists.
- Fail-closed rate limits, CSP, cron HMAC and stable error codes.
- An append-only `audit_log`, enforced by policy only.
- A CI db-security suite that rebuilds every migration on PG16. The extra suites are sourced by security.sh, so they already gate merges.
- E2E and a11y workflows, and AR/EN key parity enforced by the type system (about 1,444 keys; unverified figure).
- Good invitation lifecycle and cent-exact realized P&L.
- `post_cash_movement` with locks, cent checks and an execute allowlist. It is a good base for the ledger.

**Domain fit for the target is low (about 15–20%).** None of the following exist:
- Institution tenant, eligibility/KYC.
- Multi-stream due diligence, valuation, committee/recusal, maker-checker.
- Versioned disclosure.
- Offering/subscription/escrow/allocation.
- Double-entry cash ledger, payment rails, reconciliation.
- Event-sourced cap table, share classes or lockups.
- Shariah scholar roster, panels or versioned rulings.
- Post-issuance (distributions, NAV, votes, statements), transfer windows or ROFR.

The parts that do exist actively contradict the vision:
- Anonymous `public_*` RPCs and anon grants on `brands` and `shariah_decisions`.
- A public trade desk, and a sitemap that lists every instrument.
- Open signup, including consumer Google OAuth.
- Shariah is hard-wired as the only gate, through couplings C1–C6:
  - `review_submission` fuses the listing decision with the halal ruling;
  - `set_instrument_published`;
  - the buy-block in `place_order`/`match_order`;
  - mass-cancel through `cancel_shariah_blocked_buys`;
  - open RLS;
  - navigation.

  Rulings are keyed by symbol only, under a global `shariah_board` role.
- Single-admin `issue_units` with no cash, no supply cap and audit written outside the transaction.
- Single-entry simulated cash: admin-typed deposits, no holds or escrow, no reconciliation. Plus `ON DELETE CASCADE` on financial tables.
- An investor assistant whose service-role read sends every submission document, including undisclosed ones, to the model.

**Distance to production.** 14 phases (0–13).
- The serial sum of the MVP phases (0–8) is about 38–46 weeks.
- **MVP ≈ 10–11 months**, with Phases 3∥4, 5∥6 and 7 overlapped. **Full scope ≈ 15–17 months** for a squad of 5–7, assuming owner decisions arrive on time. That squad includes a Shariah-governance analyst and a treasury/finance analyst.
- **Live money (Phase 12 M2) is not time-boxed.** It depends on a licensed custodian (bank or PSP under CMA/SAMA) and on a legal opinion.
- The critical path is: migration ledger → lockdown → tenant (and Shariah gate) → roles/eligibility → audit and maker-checker → ledger core → DD/committee/Shariah board → disclosure → offering/escrow/allocation → cap table → reconciliation → go-live gates.

**Recommended MVP cut (Phases 0–8 plus Phase 12 M1).**
- Covers proposal → DD (with optional Shariah board) → valuation → committee → disclosure → subscription → escrow → allocation → issuance to the cap table.
- Everything is private, behind SSO/MFA, on a production-grade double-entry ledger running in **simulated** money mode with a visible banner.
- Distributions, NAV, votes, rescreening and purification, and transfer windows with DvP follow in Phases 9–10. The live-money switch comes later.

**Verification note.** Unverified figures in this document: "1,444-key parity", "Shariah granted three times (20260708090828:72, 20260924100100:72, 20260925100000:446)" (only the first is spot-checked) and the `toLocale*` line numbers. The Shariah couplings C1–C6 come from the concept document. The function names (`review_submission`, `cancel_shariah_blocked_buys`, `current_shariah_status`, `public_shariah_rulings`, `shariah_decisions_enforce`) were confirmed to exist in supabase/migrations, but their call sites were not re-traced. **Line references to be re-verified at Phase 0 kickoff.**

## 2. Target architecture & data model

**Principles**
- Additive only: expand → backfill → contract.
- Every business table carries `institution_id`.
- All state transitions go through SECURITY DEFINER RPCs with `search_path` pinned, EXECUTE granted to service_role only, an idempotency key, and the audit row written in the same transaction.
- Append-only, hash-chained ledgers for audit, cap table, cash journals, Shariah rulings and disclosures.
- **Money:**
  - Amounts are BIGINT halalas (minor units) with a currency.
  - Every movement is a balanced `ledger_journal` (Σdebit = Σcredit) written only by `post_journal`.
  - Every account carries `mode` (simulated | live), and a journal can never mix modes.
  - `cash_balance` is a projection.
- **Shariah:**
  - Exactly one predicate, `shariah_gate(brand_id)`, is consulted by every coupling.
  - Behavior is driven by the institution's Shariah mode and the offering's `shariah_required` flag.
  - When the mode is `disabled`, the gate returns pass and no Shariah UI renders.
- `brands` is kept and wrapped (view `instruments`); the rename is the very last step.
- Asset classes come from `asset-classes.ts` only. A DB `asset_classes` reference table or CHECK must match it, verified by a parity test. The hard-coded `NOT IN (...)` in `set_instrument_published` is removed.
- Offering fields come from `offering-schema.ts` only. Approved terms are copied into typed `offerings` columns and an immutable disclosure version, which avoids the 16 KB jsonb cap.
- User deletion is pseudonymization (never a hard delete of rows referenced by financial records), compatible with RESTRICT FKs and PDPL erasure.

**New tables, by module**

| Module | Tables |
|---|---|
| Tenancy | `institutions` (bilingual name; `money_mode` simulated \| live, default simulated, one-way; `settings` jsonb: enabled DD streams, allowed email domains, SSO, AI opt-in, Hijri display, budgets, email sender), `institution_members` (`institution_role` enum), `role_permissions` matrix, `institution_terminology_overrides`. `profiles` gains email, institution_id, IdP subject and bilingual name. `companies` gains `institution_id`, `unit_type` (lab/spin_out/internal_company/fund) and legal fields; `plan` is deprecated |
| Shariah config (Phase 2) | `institution_shariah_settings` (mode disabled\|optional\|mandatory, panel size, quorum, decision rule, AAOIFI SS-21 screening thresholds, rescreen interval, SLA, `trading_effect`). `shariah_required` on `product_submissions`/`brands`, later copied to `offerings`; it cannot be opted out after approval. Function `shariah_gate(brand_id)` |
| Identity/eligibility | `investor_profiles` (category, kyc_status, kyc_expires_at, verified_by), `eligibility_rules` (versioned), `investor_limits`, `conflict_declarations`, `kyc_documents` (private bucket) |
| Governance | `pending_actions` (maker, checker ≠ maker, payload_hash, expiry), `audit_log` plus `prev_hash`/`row_hash`/`institution_id` and an immutability trigger, `schema_migrations_applied` ledger |
| Cash ledger (Phase 5) | `ledger_accounts` (type: investor_wallet, investor_hold, offering_escrow, issuer_proceeds, fee_revenue, vat_payable, distribution_payable, suspense, rail_clearing, external_bank; `mode`; owner), `ledger_journals` (idempotency_key, kind, mode, hash-chained), `ledger_entries` (BIGINT halalas, debit/credit, append-only), `cash_holds`, `funding_requests`, `withdrawal_requests` (maker-checker), `payment_rails`, `rail_events` (signed webhooks), `rail_statements`; view/projection `cash_balance`; the legacy `cash_ledger` is wrapped and then frozen |
| Money operations (Phase 12) | `recon_runs`, `recon_breaks`, `money_mode_readiness` (checklist items, evidence, sign-off), `money_mode_switches` (two approvers, cool-off, executed_at), `aml_events` (log-only while simulated), `ledger_limits` |
| Diligence | `review_streams`, `review_tasks`, `review_findings`, `rfi_threads`, `submission_events` (hash-chained), `valuations` |
| Shariah board (Phase 6) | `shariah_scholars`, `scholar_qualifications` (verified), `scholar_expertise` (by asset class), `scholar_availability`, `scholar_coi_declarations`, `shariah_boards`, `shariah_board_members`, `shariah_nominations` (issuer-select / auto / admin override with maker-checker; score inputs stored), `shariah_reviews` (panel, quorum, SLA), `shariah_votes` (AR/EN reasoning), `shariah_rulings` (versioned, insert-only: fatwa text, dissent, purification ratio, screening snapshot, valid_until, signed PDF sha256), `shariah_ruling_conditions`. The legacy `shariah_decisions` is mapped through a view |
| Committee | `committees`, `committee_members`, `committee_meetings`, `committee_votes`, plus a quorum rule; DB functions `can_review()` and `approve_offering()` |
| Disclosure/legal | `disclosure_versions` (version, lang, content, sha256, approved_by, effective_at, immutable), `disclosure_documents`, `investor_acknowledgements`, `legal_documents`, `user_acceptances`, `consent_records`, `dsr_requests` |
| Primary issuance | `offerings` (status enum and transition function, window, min/max raise, price, per-investor min/max, allocation_method, disclosure_version_id, `shariah_required` copied), `subscriptions` (idempotency_key, ack_version, hold_id), `allocation_runs`, `allocations`, `issuance_batches`. Escrow is an `offering_escrow` ledger account, with no separate `escrow_ledger` table |
| Cap table | `share_classes` (rights, votes, transferable, decimals, authorized_units), `cap_table_events` (issue/transfer/redeem/lock/unlock/corporate_action, hash-chained), `cap_table_lots` (locked_until), `legacy_positions` (archive of simulated holdings). `positions` becomes a projection and gains an `instrument_id` FK |
| Post-issuance | `distribution_events`, `distribution_entitlements` (paid via `distribution_payable` journals), `instrument_valuations` (NAV), `statements`, `corporate_actions`, `resolutions`, `ballots`, `exit_events`, `notifications` (in-app inbox), `shariah_rescreen_runs`, `purification_notices` |
| Secondary | `transfer_windows`, `transfer_requests`, `rofr_offers`, `window_clearing_runs`, `dvp_settlements` (one atomic link between a cap-table event and a ledger journal) |
| AI | `assistant_interactions` (append-only) |

```mermaid
erDiagram
  institutions ||--o{ institution_members : has
  institutions ||--|| institution_shariah_settings : configures
  institutions ||--o{ companies : owns
  companies ||--o{ product_submissions : proposes
  product_submissions ||--o{ review_tasks : DD
  product_submissions ||--o{ shariah_reviews : screens
  shariah_reviews ||--o{ shariah_votes : casts
  shariah_reviews ||--o{ shariah_rulings : issues
  shariah_scholars ||--o{ shariah_votes : votes
  product_submissions ||--o{ valuations : values
  product_submissions ||--|| offerings : becomes
  committees ||--o{ committee_votes : casts
  offerings ||--o{ disclosure_versions : discloses
  offerings ||--o{ subscriptions : receives
  subscriptions ||--o{ cash_holds : holds
  ledger_journals ||--o{ ledger_entries : balances
  ledger_accounts ||--o{ ledger_entries : posts
  offerings ||--o{ allocation_runs : allocates
  allocation_runs ||--o{ cap_table_events : issues
  share_classes ||--o{ cap_table_events : classifies
  cap_table_events }o--|| positions : projects
  investor_profiles ||--o{ subscriptions : eligible
  instruments ||--o{ transfer_windows : opens
  transfer_windows ||--o{ rofr_offers : offers
  transfer_windows ||--o{ dvp_settlements : settles
```

## 3. Phases

**Rules that apply to every phase**
- Each migration is a new forward file with a descriptive name, applied in Lovable byte-for-byte and in filename order.
- It is recorded in `schema_migrations_applied`.
- `types.ts` is regenerated after the apply, and the `Untyped`/any casts are removed.
- Code that calls a new RPC ships only after its migration is confirmed applied. Use feature flags in `ops_settings`.
- `ALTER TYPE ... ADD VALUE` goes in its own migration. This applies to the new ledger kinds and journal kinds, and to Shariah enums.
- No editing of applied migrations, and no history rewrite or force push.
- `run.sh` must pass for every migration.
- Any change to an AGENTS.md invariant updates AGENTS.md and docs/interface-development-audit.ar.md in the same PR. Expected in:
  - Phase 0: asset-class reference table.
  - Phase 1: assistant stopgap.
  - Phase 2: Shariah optional and the single gate.
  - Phase 5: ledger single writer and simulated-funds banner.
  - Phase 8: offering fields moving to typed columns.
  - Phase 11: assistant document sources.
  - Phase 12: the live-money switch.

**Migration ordering notes (validated against the repo).**
- The latest repo migration is `20261008030000_offerings_all_classes_and_security_review.sql`, which holds the latest `product_submissions_guard` and `set_instrument_published`. Every new migration is dated after it (`202612…` onwards).
- The live `match_order` is in `20260926101600_fixer_market_rules.sql`.
- Cash movement code is in `20260926100600_engine_money_fixes.sql` and `20260926100900_money_execute_allowlist.sql`.
- `review_submission` is defined in `20260926101000_submission_lifecycle.sql` and later.
- The Phase 2 `shariah_gate` rewrite and the Phase 5 ledger wrapper must `CREATE OR REPLACE` from those latest bodies, not from earlier ones.

**Phase 2 slice as implemented (migrations `20261020090000`–`20261020090300`).**
- Signature departure: `is_institution_member(_institution_id uuid)` and `is_institution_admin(_institution_id uuid)` take only the institution and use `auth.uid()` internally, instead of the spec's `(uid, inst)`. This avoids a cross-tenant membership oracle (any caller could otherwise probe other users' memberships).
- `match_order` is the only order-placement buy-block: the repo has no separate `place_order` Shariah check, so no fifth function was rewired. Its `SHARIAH_BLOCKED` raise and defensive cancel now call `shariah_buy_blocked(brand_id)`.
- Rewired couplings (latest bodies copied verbatim, only the Shariah predicate changed): `set_instrument_published` (from `20261008030000`), `approve_listing` (from `20260926101000`), `match_order` (from `20260926101600`), `shariah_decisions_enforce` (from `20260924100200`).
- Intentionally unchanged in slice 1: `current_shariah_status` (the gate calls it), `review_submission`, `integrity_report`, `public_market_data`; they still read `current_shariah_status` directly. (`review_submission` and `integrity_report` moved to the gate in slice 2.)
- `supabase/tests/security.sh:227` (authenticated SECURITY DEFINER allowlist, "RLS helpers + market data") now also lists `is_institution_admin` and `is_institution_member`; the anon list at :226 stays empty. Trigger and gate functions are kept off both lists by explicit REVOKE.
- The harness re-apply loops in `security.sh` (around lines 151 and 975) append the four new files so their idempotency and the Phase 1 lockdown self-check are exercised on re-run.

**Phase 2 slice 2 as implemented (migrations `20261101090000`–`20261101090200`; owner steps in `docs/internal-ipo/phase-2-slice-2-owner-steps.md`).**
- `integrity_report.published_ready` and `review_submission`'s approval precondition now use the gate: `compliant` or `not_applicable` counts as ready. Under `mandatory` this equals the old `= 'halal'` check (self-checked).
- `public_*` market RPC signatures and return types are unchanged (the `20261015090000` lockdown list still matches). The gate is exposed separately via `public_shariah_gates()` (authenticated only). "Not Shariah-screened" (`not_applicable`) is a distinct label, never shown as non-compliant.
- `shariah_required` write path: the guard derives it from the company's institution mode (mandatory/disabled force true, optional keeps the issuer's choice); `approve_listing` (copied from `20261020090300`) syncs it to `brands` before the gate check.
- Institution scoping: memberships backfilled into the default institution, signup trigger `trg_auth_user_default_institution`, brand/company/order/trade/position reads and `public_*` scoped to `my_institution_ids()`; `platform_admin` stays global. Behavior is identical with the single default institution.
- Audited service-role admin RPCs, with the UI at `/admin/ops?tab=institution` (no new route file). Maker-checker is not required yet (Phase 4).
- The app degrades gracefully before the migrations are applied (`PGRST202`/`42883` show a "pending database update" notice and keep the old behavior).
- Hazard: `20261020090100` must never be re-run after optional(false) rows exist. Tests creating such rows roll back (`supabase/tests/extra/s_institution_scoping.sh`).
- Remaining Phase 2 scope: per-offering copy to `offerings`, SS-21 screening thresholds and panel/quorum settings in the UI, `dsr_erase_user`, `money_mode`, and `audit_log.institution_id` backfill.

### Phase 0: Foundations & hygiene (S–M, 2–3 wks, no dependencies)
- **Goal:** a safe pipeline for everything that follows.
- **Scope:**
  - Migration ledger and drift check; deployed `match_order`, `post_cash_movement`, `review_submission` and other function-definition hashes added to `integrity_report`. Gaps: "Migration hygiene", "No drift test".
  - Make ESLint and lint:a11y blocking; add a nightly a11y run on main.
  - Port the cross-tenant RLS vitest to the local stack or SQL ("Cross-tenant RLS vitest is skipped in CI").
  - Remove or quarantine `drizzle/`.
  - Single source modules for role enums and asset classes, with DB parity tests ("Role enums duplicated", "Asset class list duplicated").
  - i18n parity test (empty, identical and placeholder mismatches); `t(key, params)` with ICU-lite and Arabic plurals.
  - Missing-key handling: dev throws, prod logs to the error tracker ("Missing translations fail silently").
  - Unified date/money formatters, with money in halalas (minor units) and a currency. Add a lint rule that bans bare `toLocale*`. Fix company.submissions:172, admin.submissions:227, submission-documents:158, invitation.tsx:40, calendar.tsx:35 and 157 (line numbers unverified).
  - Split admin.investors.tsx (1,083 lines), company.settings and access-requests into subcomponents before Phase 3 touches them.
  - submission-documents: begin signed upload and sha256 capture (completed in Phase 6).
  - Structured logs with request id, an error tracker with PII scrubbing, and `/api/public/health`.
  - Confirm PITR and document RPO/RTO.
  - Glossary expanded to about 80 terms, now including the Shariah terms (fatwa, purification, panel) and the ledger terms (escrow, hold, settlement), with counsel sign-off pending.
  - Re-verify every line reference in this roadmap.
- **Migrations:** `20261201_000_migration_ledger.sql`.
- **Exit criteria:** CI is fully blocking; drift is reported; formatters are unified; parity tests are green; missing keys throw in dev; the three large files are split.

### Phase 1: Private lockdown (M, 2 wks; depends on Phase 0's migration ledger)
Phase 1 can start in parallel with Phase 0 but cannot exit before it. Tenant-scoped replacements come in Phase 2.
- **Status (2026-11):** lockdown implemented as `20261015090000_private_lockdown_anon.sql` (replaces the planned `20261205_000_revoke_anon_market.sql`); private mode is unconditional and all market reads run as the signed-in user. Exit requires the owner to apply the migration per `docs/internal-ipo/phase-1-lockdown-owner-steps.md`. The audit-read compliance role is deferred to Phase 4.
- **Goal:** nothing reaches the public.
- **Scope:**
  - Revoke anon on:
    - every `public_*` RPC, including `public_shariah_rulings`;
    - `search_companies_public` and `get_company_by_slug_public`;
    - `shariah_decisions` (granted at 20260708090828:72; also reportedly at 20260924100100:72 and 20260925100000:446, unverified);
    - the `brands_public_read_published` policy.

    Gaps: "Public and anon market exposure", "anon-granted public_* RPCs", "Public SECURITY-APPROVED RPCs".
  - Feature flag `private_mode` that hides the public market routes and nav.
  - **Release order:**
    1. Ship the `private_mode` flag and the authenticated replacements for the `brands` read and the `public_*` reads, then turn the flag on.
    2. Update the e2e/a11y fixtures that browse anonymously.
    3. Only then apply `20261205_000_revoke_anon_market.sql`.

    Before dropping `brands_public_read_published`, confirm an authenticated SELECT policy exists, so signed-in users keep read access.
  - **Assistant stopgap:** the `/api/instrument-assistant` endpoint is disabled by an `ops_settings` flag, or limited to documents of published instruments only, until Phase 11. Update the AGENTS.md assistant rule in the same PR. Remove the assistant mount from `market_.$slug.tsx:189`.
  - robots: Disallow everything except `/` and `/legal`. Sitemap: landing and legal only. X-Robots-Tag noindex and noindex meta in `__root.tsx`.
  - Gate `docs.*`.
  - Disable open signup and the Google OAuth provider in Supabase Auth, and remove the sign-up and Google buttons from auth.tsx. Login is invite-only until SSO arrives ("Open self-signup").
  - Gate trading entry points (`place-order`, `order-mutations`, `book`, `cash`) behind `private_mode`.
  - Add the **"Simulated funds / أموال تجريبية" banner** (static, i18n key) on every surface that shows a cash figure. In Phase 5 it becomes driven by `money_mode`.
  - Inventory every `src/routes/api/**` route and every Supabase edge function (and the `src/routes/lovable` directory), recorded in docs/interface-development-audit.ar.md ("Public API routes not inventoried").
  - Add a temporary authenticated `/offerings` placeholder.
- **Migrations:** `20261205_000_revoke_anon_market.sql` (applied last, per release order).
- **Tests:**
  - security.sh asserts that anon gets permission-denied or zero rows for every function and table, including the Shariah rulings.
  - Authenticated users still read `brands`.
  - e2e checks that anonymous users are redirected, that Google sign-in and sign-up are absent, and that the banner is visible on cash views.
- **Exit criteria:** an automated anonymous probe reads 0 rows; the SSR HTML has no instrument names; the assistant cannot send any unpublished document; API inventory recorded; Phase 0 ledger in place.

### Phase 2: Institution tenancy + Shariah settings & gate (XL, 5–7 wks, dependency: Phase 0)
- **Goal:** add the tenant root, make Shariah a per-institution setting behind one gate, and keep today's behavior byte-for-byte for the default institution.
- **Scope:**
  - "No institution tenant layer above companies" (all panels).
  - "profiles table has no institution, eligibility or email"; fix the N+1 `getUserById` via profiles.
  - "SaaS residue" (`unit_type` replaces `plan`).
  - "Missing referential integrity on symbol text" (`instrument_id` FK, NOT VALID then VALIDATE).
  - Change financial-table `ON DELETE CASCADE` to RESTRICT ("Financial records cascade-deleted").
  - Deleting a user becomes pseudonymization (profile PII scrubbed, auth user disabled) through a `dsr_erase_user` RPC. This must ship with or before `fin_fk_restrict`; Phase 7 DSR builds on it.
  - Email infrastructure is tenant-aware (per-institution sender and templates), with legal-notice delivery guarantees: logged and re-sendable ("Email infra not tenant-aware").
  - Add `institutions.money_mode` (default `simulated`; the CHECK allows only `simulated` until Phase 12 M2).
  - **Shariah settings:**
    - Add `institution_shariah_settings` with mode `disabled | optional | mandatory`, panel size, quorum, decision rule, SS-21 thresholds, rescreen interval, SLA and `trading_effect`.
    - Backfill the default institution to `mode='mandatory'`, which preserves current behavior.
    - New institutions default to `optional`, subject to owner confirmation in the onboarding checklist.
  - **Per-offering flag:**
    - Add `shariah_required` on `product_submissions`/`brands`.
    - It is forced true in `mandatory` mode, chosen by the issuer in `optional` mode, and forced false in `disabled` mode.
    - It becomes immutable after approval (guard trigger built on the 20261008030000 `product_submissions_guard`).
  - **`shariah_gate(brand_id)`** returns pass, fail or not_screened based on the mode, `shariah_required` and `current_shariah_status`. Couplings C1–C6 are rewired to call only the gate:
    - `review_submission` listing path;
    - `set_instrument_published` (from the 20261008030000 body);
    - the buy-block in `match_order` (from the 20260926101600 body) and in `place_order`;
    - `cancel_shariah_blocked_buys`;
    - the `shariah_decisions` RLS (institution-scoped);
    - navigation (Shariah items render only when mode ≠ disabled).

    The global `shariah_board` role is preserved for now and scoped to the institution.
  - Institution settings page (new), including a Shariah tab (mode and parameters, with maker-checker once Phase 4 lands).
- **Migrations, in order:**
  1. `..._institutions.sql` (institutions incl. `money_mode`, institution_members, helpers `is_institution_member` and `has_institution_role`, SECURITY DEFINER, granted to authenticated)
  2. `..._institution_id_nullable.sql` (on companies, brands, submissions, orders, trades, positions, portfolios, cash_ledger, audit_log, documents, invitations, access_requests, shariah_decisions, shariah_decision_audit)
  3. `..._backfill_seed_institution_not_null.sql`
  4. `..._rls_institution_scope.sql` (rewrite policies; institution_id indexes)
  5. `..._profiles_extend.sql`
  6. `..._instrument_fk.sql`
  7. `..._dsr_erase_user.sql`
  8. `..._fin_fk_restrict.sql`
  9. `instruments` view over `brands`
  10. `..._shariah_mode_enum.sql` (enum in its own file)
  11. `..._institution_shariah_settings.sql` (table plus backfill: default institution `mandatory`)
  12. `..._shariah_required_flag.sql` (column, backfill `true` for every existing submission and brand, immutability guard)
  13. `..._shariah_gate.sql` (function and C1–C6 rewire; behavior-preserving under `mandatory`)
- **Pages:**
  - `__root.tsx` and `_authenticated/route.tsx` gain an institution context provider.
  - admin.companies becomes the unit registry.
  - Modified: company.settings, workspace, access-requests (scoped to the institution), mode-switcher.
  - Institution settings (with a Shariah tab); `src/routes/email/*` tenant sender.
  - Nav reads the Shariah mode.
- **Tests:**
  - A two-institution security.sh matrix (SELECT/UPDATE/DELETE/RPC) generated from `pg_policies`.
  - Deleting a user with financial history pseudonymizes rather than fails.
  - **A golden test** shows that the default institution (mandatory) behaves identically before and after the gate rewrite. It covers publish refusal, the buy-block and mass-cancel.
  - Mode matrix (disabled / optional+required / optional+not required / mandatory) × the C1–C6 couplings.
  - `shariah_required` cannot change after approval.
- **Exit criteria:**
  - No cross-tenant leakage on any table or RPC.
  - `dsr_erase_user` works under RESTRICT FKs.
  - Emails use the tenant sender and are logged.
  - No code path checks Shariah status except through `shariah_gate` (grep test).
  - The default institution's regression suite is green.

### Phase 3: Identity, roles, eligibility (L, 4 wks, dependency: Phase 2)
- **Status: PARTIAL (not done).** Migrations `20261201090000..20261201090300` add `compliance_officer`, the `role_permissions` matrix with `can()`, `investor_profiles`, versioned insert-only `eligibility_rules`, `conflict_declarations` and the read-only `investor_eligibility()` check (not enforced on trading until Phase 8). Owner decision 3 is captured as per-institution settings with placeholder defaults (`phase-3-eligibility-settings.md`). Apply steps and the deferred list (new Shariah/treasury roles, multiple roles per membership, SSO/MFA, area layouts, capability-map nav, KYC upload rate limits, KYC private bucket) are in `phase-3-owner-steps.md`. Exit criteria are not met.
- **Scope:**
  - "Role model is market/SaaS-shaped". `institution_role` and `unit_role` enums are created in their own migrations. Also:
    - the `role_permissions` matrix table (a prerequisite for Phase 4);
    - multiple roles per membership;
    - deprecation of `trader` and `brand_manager`;
    - new roles `shariah_secretary`, `shariah_scholar` (institution-scoped, replacing the global `shariah_board`) and `treasury_operator`.
  - "No investor eligibility / KYC / caps model": investor_profiles, eligibility_rules, limits and `is_eligible(user, offering)`.
  - "Conflict-of-interest / recusal not modeled" (declarations only).
  - SSO via OIDC/SAML with a domain allowlist. Password login is allowed only for invited external committee members and **external Shariah scholars**.
  - MFA with an aal2 check in server middleware for privileged roles, including scholars and treasury operators.
  - Area layout routes `_admin`, `_committee`, `_issuer`, `_participant` and `_shariah` with beforeLoad role checks and 403 states, plus an idle timeout. Gaps: "Auth guard is client-only", "Admin, Shariah and company routes are flat".
  - Nav built from a capability map (fixes the duplicate `/access-requests` and the unguarded admin links).
  - Admin investor search: prefix and name search over `profiles`, server-paginated ("Admin investor lookup by exact e-mail only").
  - Per-user fail-closed rate limits extended to invite, join, KYC upload and download ("Rate limits cover public writes and the assistant only").
  - Recertification, deprovisioning and the leaver policy.
  - Request-access becomes an SSO-authenticated request to join a unit or become eligible.
- **Pages:**
  - Modified: auth.tsx, request-access, join.$slug, invite.$token (domain check), app-shell, roles.functions, role-labels.
  - admin.investors is split into Participants/Eligibility/KYC/Caps tabs (the ReferencePrice and Listing cards are removed).
- **Tests:** RBAC matrix covering every server function × role; aal1 is refused on privileged RPCs; eligibility rejection codes NOT_ELIGIBLE, KYC_EXPIRED, CAP_EXCEEDED; rate-limit tests per endpoint.
- **Exit criteria:** SSO and MFA are live; an eligibility check is callable from the DB; investor search paginated; rate limits fail closed.

### Phase 4: Audit integrity & maker-checker (M–L, 3 wks)
Dependencies: Phase 2. The `role_permissions` matrix from Phase 3 must be applied first, and routing eligibility actions through maker-checker lands after Phase 3.
- **Scope:**
  - Audit hash chain per institution, plus a BEFORE UPDATE/DELETE trigger that raises even for service_role, on `audit_log` and `shariah_decision_audit`. Gaps: "Audit is application-written", "append-only not enforced at DB level". Do **not** re-revoke authenticated INSERT; that is already done.
  - The chain is seeded only after the Phase 2 `institution_id` backfill on `audit_log` has completed. Genesis `prev_hash` is computed per institution over existing rows, in `id` order, in the same migration that installs the immutability trigger.
  - DB triggers that capture membership and role changes.
  - Move JS `writeAudit` calls into RPCs: issueUnits, adjustCash, setTraderRole, addCompanyMember.
  - `pending_actions` plus `execute_pending_action` (checker ≠ maker, role check, payload hash). The following route through it:
    - role grants, unit creation and committee composition;
    - cash adjustments and eligibility (after Phase 3);
    - issuance;
    - **changes to the Shariah mode and settings**, which are one-way once an offering is approved.
  - Gate `issue_units` and `adjustCash` as break-glass only, behind maker-checker.
  - Idempotency keys on `post_cash_movement` and `match_order`.
  - Before append-only triggers land on `cash_ledger`, `trades` and `unit_issuances`, either retire `supabase/ops/go_live_reset.sql` and `launch_bundle` or rewrite them to use a session-scoped bypass GUC that only the migration role can set. Do not wait for Phase 13.
  - Append-only on `cash_ledger`, `trades` and `unit_issuances`.
  - `integrity_report` gains an `audit_chain_intact` check, with the daily head hash exported.
- **Pages:** new maker-checker inbox; company.audit and an institution audit view with server pagination and signed export; auditor role.
- **Tests:** self-approval refused; tampering detected; retried requests do not double-post; reset scripts still run (or are retired); Shariah-mode change requires a checker.
- **Exit criteria:** self-approval is refused in SQL; a tampered row is flagged by `integrity_report`; every privileged JS `writeAudit` call has been removed.

### Phase 5: Ledger core — double-entry cash, holds, PaymentRail (L, 4–5 wks)
Dependencies: Phase 4 (append-only and maker-checker) and Phase 2 (`money_mode`). Phase 5 may run in parallel with Phase 6 and must exit before Phase 8.
- **Goal:** a production-grade double-entry ledger, operated in **simulated** mode, that the offering, distribution and DvP flows post into.
- **Scope:**
  - Add `ledger_accounts`, `ledger_journals` and `ledger_entries`:
    - amounts are BIGINT halalas;
    - each account carries `mode`;
    - entries are append-only and hash-chained, with an idempotency key per journal.
  - **`post_journal(kind, legs[], idempotency_key)`** is the single writer:
    - it checks balance (Σ = 0), mode homogeneity and the non-negative wallet rule;
    - locks are taken in a deterministic account-id order;
    - the audit row is written in the same transaction.

    It is granted to service_role only and added to the execute allowlist.
  - Account chart per institution: investor_wallet, investor_hold, offering_escrow, issuer_proceeds, fee_revenue, vat_payable, distribution_payable, suspense, rail_clearing, external_bank.
  - **Seed and backfill:** each user's current `cash_ledger` balance becomes an opening journal (external_bank → wallet, `mode=simulated`). An invariant asserts that the old balance equals the new projection for every user.
  - **Wrapper:**
    - `post_cash_movement` is rewritten to call `post_journal`, from the 20260926100600/100900 bodies, keeping its signature;
    - `cash_balance` becomes a projection over `ledger_entries`;
    - `match_order` cash legs post journals.
  - `cash_holds` (wallet → hold) with release and capture.
  - **PaymentRail interface** (`src/lib/money/rail.ts`) with a `SimulatedRail` implementation. Funding goes rail → rail_clearing → suspense → wallet. `rail_events` uses signed webhooks (HMAC), even in simulation.
  - `funding_requests` replaces admin-typed deposits. `withdrawal_requests` go through maker-checker.
  - AML hooks: log-only into `aml_events` while the mode is simulated.
  - The banner becomes data-driven: it shows whenever the institution's `money_mode='simulated'`, on cash, subscription and portfolio views, in AR and EN. It also appears in PDFs and emails ("Simulated funds / أموال تجريبية").
  - Update the AGENTS.md money invariant: `post_journal` is the only writer, and no direct writes to the ledger tables.
- **Migrations, in order** (after the Phase 4 files):
  1. `..._ledger_enums.sql` (account type, journal kind, mode; one file per `ADD VALUE` batch)
  2. `..._ledger_tables.sql` (accounts, journals, entries, append-only and hash triggers)
  3. `..._post_journal.sql`
  4. `..._ledger_seed_accounts.sql` (chart per institution)
  5. `..._ledger_backfill_opening_balances.sql`
  6. `..._cash_wrapper_projection.sql` (`post_cash_movement` → `post_journal`, `cash_balance` projection)
  7. `..._cash_holds.sql`
  8. `..._funding_withdrawal_rails.sql` (requests, payment_rails, rail_events)
- **Pages:**
  - Modified: cash views (`src/lib/trading/cash` UI); admin "Cash adjust" becomes funding/withdrawal approvals in the maker-checker inbox.
  - New: investor wallet & statement page, `admin.ledger` (journals explorer, read-only), simulated-funding console (treasury_operator).
  - Global `SimulatedFundsBanner` component.
- **Tests:**
  - Property tests: every journal balances; no mixed-mode journal; no negative wallet; idempotent retry posts once.
  - Old balance equals the projection after backfill.
  - Concurrency: parallel holds on one wallet.
  - Webhook signature rejection.
  - Direct INSERT into `ledger_entries` is refused for authenticated users and for service_role outside `post_journal`.
- **Exit criteria:** every cash movement in the codebase goes through `post_journal`; the projection equals the ledger; the banner renders on every money surface in AR and EN; `integrity_report` gains `ledger_balanced` and `projection_matches`.

### Phase 6: Proposal, DD, valuation, committee + Shariah board (XL, 7–8 wks, dependencies: Phases 3 and 4)
- **Scope (DD/committee, from v1):**
  - "Only one review gate (Shariah)" and "Shariah is the only review gate": `review_streams` configured per institution. Shariah is a stream that is active when the mode is not `disabled` and the offering has `shariah_required`. `shariah_decisions` is mapped through a view.
  - Nav and route labels for Shariah come from the institution's enabled streams. Remove the hard-coded Shariah nav items ("Shariah wording is hard-wired in navigation").
  - "No valuation stage".
  - "No committee approval, quorum, voting or recusal".
  - "Status columns are free text": an enum plus `transition_offering()` as the single writer.
  - "No draft, withdraw, amend or resubmit flow".
  - "Offering schema is too thin" and "Weak validation": sections, field kinds and cross-field rules in `offering-schema.ts`. This includes a Shariah section (issuer toggle in optional mode, scholar preference).
  - "Document handling is not production grade": signed direct upload, magic bytes, AV scan, document type, sha256, no deletes after submission, access logging.
  - "No reviewer-company Q&A".
  - "Review queue is capped": pagination, assignment, SLA.
  - `submission_events` hash-chained timeline.
  - Replace the gate in `set_instrument_published` with "all required streams cleared". For the Shariah stream, "cleared" means `shariah_gate` returns pass.
  - New migrations must build on the **20261008030000** versions of `product_submissions_guard` and `set_instrument_published`.
- **Scope (Shariah board):**
  - Roster: `shariah_scholars` (internal or external), verified qualifications, expertise by asset class, availability, COI declarations; `shariah_boards` and their members.
  - **Nomination engine** with three paths, all recorded in `shariah_nominations` with score inputs stored for replay:
    1. **Issuer-select:** the issuer picks from the roster, and the secretary confirms.
    2. **Auto-nominate:**
       - Filters: active, no COI, load under cap, available.
       - Score: expertise match, load, rotation, repeat-pairing penalty.
       - Constraints: independent majority, expert chair.
    3. **Admin override:** maker-checker through `pending_actions`.
  - Panels: quorum from the settings; a reserve scholar is promoted on recusal; SLA reminders and escalation via the notifications job.
  - Lifecycle: `shariah_reviews` → `shariah_votes` (AR/EN reasoning) → **versioned insert-only `shariah_rulings`**. A ruling holds the fatwa text, dissent, purification ratio, screening snapshot, valid_until, signed PDF sha256 and `shariah_ruling_conditions`. A new ruling supersedes the old one, and nothing is updated in place.
  - **Split `review_submission`** into a compliance/listing review (`review_submission_compliance`) and `record_shariah_ruling`, which only the chair can call once quorum is met. The legacy path is kept behind a flag for one cycle, then removed.
  - Rulings register per institution, visible according to the Shariah settings: by default to members, and to eligible investors at disclosure.
- **Migrations, in order:**
  - DD/committee:
    1. `review_streams`/tasks/findings/rfi
    2. `submission_events`
    3. `valuations`
    4. committees/meetings/votes plus `can_review`/`approve_offering`
    5. status enum (own file)
    6. `transition_offering`
    7. publish gate rewrite
  - Shariah:
    1. `..._shariah_scholars_roster.sql`
    2. `..._shariah_boards.sql`
    3. `..._shariah_nominations.sql` (+ `nominate_scholars`, `confirm_nomination`)
    4. `..._shariah_reviews_votes.sql`
    5. `..._shariah_rulings_versioned.sql` (insert-only trigger, hash chain, view mapping legacy `shariah_decisions`)
    6. `..._split_review_submission.sql`

  The `shariah_gate` reads `shariah_rulings` from this phase on.
- **Pages:**
  - company.submit: drafts, documents step, schema-driven sections, Shariah toggle and scholar selection.
  - company.submissions: stream progress, RFIs, versions, Shariah panel status.
  - admin.submissions is replaced by a DD workbench and queue.
  - shariah.review becomes the scholar review page (stream page).
  - New: valuation page, committee workspace, lifecycle.tsx stages.
  - New Shariah pages: admin Shariah settings, roster and assignments; scholar inbox and profile; chair panel; rulings register.
  - Badges: compliant / non-compliant / conditional / "Not screened" ("غير مُراجَع شرعياً").
  - Admin asset filter generated from ASSET_CLASSES, which adds the missing `fund`.
- **Tests:**
  - pgTAP/SQL coverage of transitions (allowed and refused); recusal excluded from quorum; institution configuration with Shariah off.
  - Nomination property tests: COI excluded, independent majority, deterministic given the inputs.
  - Quorum with reserve; ruling rows cannot be updated or deleted.
  - Only the chair can record a ruling, and only after quorum.
  - Admin override needs a checker.
- **Exit criteria:**
  - Every transition is covered by pgTAP (allowed and refused).
  - An institution with Shariah `disabled` can publish with no Shariah UI shown.
  - An `optional` institution publishes a non-required offering without review and a required one only after a ruling.
  - `mandatory` behaves like today.
  - Recusal is excluded from quorum, and no hard-coded Shariah nav remains.

### Phase 7: Disclosure & legal (L, 3 wks, dependency: Phase 6; may overlap Phase 6's tail)
- **Scope:**
  - "Disclosure is not versioned or immutable". When `shariah_required` is set, the disclosure embeds the effective ruling version (id and sha256).
  - "No bilingual legal text model", including the rule on which language prevails.
  - "Legal pages are static" becomes `legal_documents` plus acceptances. `legal.shariah-disclosures` renders per institution and is hidden when the mode is `disabled`.
  - A simulated-funds clause in the terms ("balances are simulated and carry no monetary claim"), required while `money_mode='simulated'`.
  - PDPL consent and DSR ("PDPL is policy text only"), building on `dsr_erase_user` from Phase 2.
  - Landing rewrite as the institution portal: no pricing, Shariah presented as optional ("Landing copy sells a public SaaS", "Copy is written for a public trading platform").
  - Vocabulary namespaces offering.*, dd.*, committee.*, shariah.*, ledger.*, etc.; formatter locale updates.
  - Per-institution terminology overrides table, which cannot override legal keys.
- **Pages:** index.tsx, legal.*, legal-page.tsx (replaced), a disclosure viewer with side-by-side AR/EN, a version diff and a ruling reference.
- **Exit criteria:** counsel sign-off on terms (including the simulated-funds clause), risk, disclosure template and glossary; overrides rejected on legal keys.

### Phase 8: Offering, subscription, escrow & allocation legs, issuance, cap table (XL, 8–9 wks, dependencies: Phases 3–7) — MVP launch
- **Scope:**
  - "No offering, round, subscription, allocation or escrow model".
  - "Issuance is not capped" (`authorized_units` per class).
  - "Primary issuance has no payment/escrow/min-raise". Escrow uses Phase 5 ledger accounts, not a separate table:
    - **subscribe:** hold, wallet → investor_hold;
    - **close:** investor_hold → offering_escrow;
    - **allocation:** capture the allocated amount, refund the remainder to the wallet;
    - **min-raise failure:** full refund;
    - **finalize:** offering_escrow → issuer_proceeds, with fee_revenue and vat_payable legs.

    Each step is one balanced journal tied to the allocation run hash. An `ops_settings` flag disables the legacy opening balance.
  - "No allocation engine": deterministic pro-rata with floor to whole units, largest remainder then timestamp, caps; inputs and hash stored; preview, then maker-checker finalize.
  - "Positions are a mutable snapshot": `cap_table_events` hash-chained with a positions projection. Issuance events and the finalize journal are committed in one transaction.
  - "No share classes, lockups or transfer restrictions"; integer vs decimal precision per class.
  - "Offering terms not frozen"; offering fields move to typed columns (AGENTS.md updated). `shariah_required` is copied and frozen on the offering.
  - Subscriptions call `shariah_gate`. A non-compliant or expired ruling blocks new subscriptions.
  - "Listing means public visibility": `approve_listing` (listing.functions.ts) is replaced by `approve_offering` then `open_subscription`.
  - `listListingHolders` replaced by a pre-offering cap-table seed.
  - Cap-table seed: backfill only after owner decision 11 is signed. By default, simulated positions are archived to `legacy_positions` and are not carried into `cap_table_events`.
  - Subscription window enforced by the DB clock.
  - Allocation and refund notices in both languages, carrying the simulated-funds banner.
  - Holder documents: allocation notice, AR/EN unit certificate with the amount in Arabic words ("No holder-facing documents").
  - `integrity_report` gains:
    - holdings = issued − redeemed;
    - allocations ≤ offered;
    - offering_escrow balance = Σ pending subscriptions;
    - issuer_proceeds = Σ captured − fees − VAT.
  - Portfolio becomes holdings & entitlements; trading widgets gated ("Portfolio is framed as a trading account", "Lockups not shown").
  - Valuation marks with nav/valuation sources.
- **Migrations, in order:**
  1. share_classes
  2. offerings and status machine (`shariah_required` copied)
  3. subscriptions (hold_id)
  4. offering journal kinds (own file)
  5. escrow/allocation/refund/finalize RPCs over `post_journal`
  6. allocation_runs/allocations
  7. cap_table_events/lots plus the `legacy_positions` archive (projection backfill from positions/unit_issuances only if decision 11 so directs)
  8. issuance_batches/finalize RPC
  9. integrity additions
- **Pages (new):**
  - `/offerings` and `offerings.$id` (participant: disclosure ack, Shariah badge, subscribe/amend/withdraw)
  - `admin.offerings.$id` (window admin)
  - `.allocation` (allocation console, showing the escrow balance)
  - `company.cap-table`
- **Pages (modified):** portfolio; workspace / brand-dashboard / platform-dashboard become the pipeline and operations dashboards.
- **Tests:**
  - Property tests: Σalloc ≤ max, no investor above their request, deterministic replay, every journal balances, escrow is zero after finalize.
  - Min-raise refunds return each wallet exactly to its pre-subscription balance.
  - Concurrency: subscribe during close, with lock order user → symbol → offering → ledger accounts by id.
  - Load test with 5k subscribers, including journal throughput.
  - Projection equals ledger (cap table and cash).
  - No simulated position appears in `cap_table_events` without decision 11.
  - Subscription is refused when the gate fails.
  - E2E: proposal → Shariah ruling → issuance.
- **Exit criteria:** pen-test passed, the go-live gates in §5 met, and Phase 12 M1 reconciliation green for 10 consecutive days.

### Phase 9: Post-issuance, distributions, Shariah rescreen & purification (L, 6 wks, dependency: Phase 8)
- **Scope:**
  - Distributions with record-date entitlements, paid by journals:
    - issuer_proceeds (or an issuer funding account) → distribution_payable → investor wallets;
    - payout uses maker-checker, and is blocked while a reconciliation break is open (Phase 12 M1).
  - **Purification:** the ruling's purification ratio is applied per entitlement, and the purified share goes to a designated account. Purification notices to holders in AR and EN.
  - **Rescreen job** (cron, using the interval from the settings):
    - it recomputes the SS-21 screening ratios and opens a `shariah_rescreen_runs` row;
    - an automated result only *proposes*, and scholars decide through a new review that issues a new ruling version;
    - expiring rulings (valid_until) trigger a review ahead of time.
  - **Non-compliance effects:**
    - block buys and subscriptions, and keep sells;
    - `trading_effect` from the settings is applied through `shariah_gate`;
    - holder notices.
  - NAV/valuation register.
  - Statements as immutable, hashed AR/EN PDFs, with cash journals, the simulated-funds watermark while simulated, and purification lines.
  - Corporate actions (realized.ts gains a `corporate_action` FillSource).
  - Resolutions/votes weighted by class, with recusal.
  - In-app notifications inbox; lifecycle email templates; remove the hardcoded URL at position-notify.server.ts:25.
  - Bilingual AR/EN emails for every lifecycle template, with a parity test ("Bilingual emails").
  - Price alerts replaced by event notifications; cron-alerts repurposed to lifecycle, rescreen and SLA jobs.
  - Realized P&L uses incremental or cached computation; replace polling with realtime. These are low-severity ("Realized P&L recomputed", "Polling UI") and may be marked accepted debt if time-boxed out.
  - Zakat summary as an optional feature.
  - Exit events (exit settlement journals).
- **Migrations, in order:**
  1. distribution_events/entitlements
  2. distribution journal kinds (own file)
  3. `pay_distribution` over `post_journal`
  4. `purification_notices`
  5. `shariah_rescreen_runs` plus the rescreen RPC
  6. NAV
  7. statements
  8. corporate actions
  9. resolutions/ballots
  10. notifications
- **Pages:**
  - Modified: portfolio_.realized, settings.notifications, admin.email-log templates, `src/routes/email/*`.
  - New: distributions, NAV, statements, votes and purification pages; the scholar rescreen queue.
- **Exit criteria:**
  - Entitlements reconcile to the cap table at the record date.
  - Distribution journals balance, and payout is refused while a reconciliation break is open.
  - Statements hash-verified; email template parity test green.
  - A rescreen produces a proposal, never a ruling, without scholar votes.

### Phase 10: Transfer windows, ROFR & DvP settlement (XL, 6–7 wks, dependencies: Phases 8 and 9)
- **Scope:**
  - "Continuous public order book contradicts...": `match_order` gated behind an open window, then retired. The atomic posting core is reused.
  - **DvP:** each cleared transfer is one transaction. It writes a `cap_table_events` transfer, a `ledger_journal` (buyer hold → seller wallet, fee/VAT legs) and a `dvp_settlements` link. Either both legs commit or neither does.
  - "No ROFR mechanism"; ROFR exercise places holds on the beneficiaries' wallets.
  - "No lockups or transfer restrictions on sell".
  - Buy-side calls `shariah_gate`, and sells remain allowed when the instrument is non-compliant.
  - Market constants moved into configuration ("Market rules hard-coded").
  - Window terms and ROFR notices with acknowledgement.
- **Pages:** trade.$symbol is replaced by an authenticated transfer-window page; order-mutations frozen during ROFR; book.functions limited to indications for eligible users only; a settlement report per window.
- **Exit criteria:** `match_order` is unreachable outside an open window; ROFR exercise is tested end to end; no cap-table transfer exists without its matching journal, and vice versa (integrity check).

### Phase 11: AI assistant re-platform (M–L, 3 wks, dependencies: Phases 7 and 8; may run in parallel with Phase 9)
- **Scope:**
  - "Service-role read sends every submission document" becomes published disclosure documents only, including published Shariah ruling PDFs. This replaces the Phase 1 stopgap; AGENTS.md is updated.
  - "No tenant scoping or eligibility check" (return 404 rather than 403).
  - "Context built from market data" becomes the offering context builder. It includes the Shariah badge and ruling version, never draft votes or panel deliberation.
  - Prompt-injection delimiting; sanitize `prospectus_url` and file names.
  - `assistant_interactions` audit table.
  - Charge quota only after resolution; per-tenant budget; `max_output_tokens`; timeout and empty-stream fallback; model id in config; drop the unused `encrypted_content`.
  - Parallel and cached PDFs; body size limit.
  - Markdown with citations.
  - Per-tenant switch to turn document attachment off and a DPA record.
  - Optional issuer and reviewer helpers, gated by role and recusal. There is no scholar helper that drafts rulings.
- **Tests:** unit tests, SSE parser, red-team suite, AR/EN golden set.
- **Exit criteria:** red-team suite passes; no undisclosed document or unpublished ruling reaches the model (asserted by test).

### Phase 12: Money operations track — reconciliation & live-money readiness (L, own track)
- **M1, reconciliation and controls** (3 wks; starts after Phase 5 and runs alongside Phases 6–8; **must exit before MVP go-live**):
  - A daily reconciliation job:
    - checks ledger vs projection, journals balanced, offering_escrow vs subscriptions, and rail_clearing vs rail statements (simulated statements from `SimulatedRail`);
    - writes `recon_runs` and `recon_breaks`;
    - **an open break blocks payouts, withdrawals and finalize**;
    - alerts go to treasury operators.
  - `ledger_limits` (per-investor and per-day), AML hooks (log-only), maker-checker on withdrawals and payouts.
  - A recon dashboard and a break workflow (investigate → adjust via maker-checker journal → close).
  - Migrations: `..._recon_runs_breaks.sql`, `..._ledger_limits.sql`, `..._payout_block_on_break.sql`.
  - Exit: 10 consecutive green days in staging, and an injected break blocks a payout (test).
- **M2, the live switch** (2–3 wks of build; **execution gated** on a licensed custodian, a legal opinion and owner sign-off; not on the MVP path):
  - `money_mode_readiness` checklist, each item with evidence and a sign-off:
    - licensed custodian/PSP contract (CMA/SAMA);
    - virtual IBANs and SARIE/SADAD connectivity on a live `PaymentRail` implementation;
    - signed webhook keys rotated;
    - 30 days of green reconciliation;
    - AML live (screening provider);
    - VAT registration;
    - DR drill;
    - pen-test including the rail;
    - counsel sign-off on the terms change.
  - `request_money_mode_switch`:
    - two distinct admins approve (maker-checker);
    - a cool-off period (e.g. 72 h) follows;
    - then it executes atomically: simulated balances are closed out to a closing journal, live accounts open at 0, `institutions.money_mode='live'` is set, and new journals must be `mode=live`.
  - **No switch back** (CHECK plus trigger).
  - The banner disappears only on live institutions.
  - Revoke any remaining direct write path to the legacy `cash_ledger`.
  - Migrations: `..._money_mode_live_value.sql` (own file: CHECK widened), `..._money_mode_readiness.sql`, `..._money_mode_switch.sql`, `..._revoke_direct_cash_writes.sql`.
  - Pages: admin money-mode page (checklist, approvals, countdown), live rail admin, rail statement import.
  - Tests:
    - the switch is refused with any item unchecked, with one approver, or during the cool-off;
    - switching back is refused;
    - after the switch, simulated balances are 0 and a mixed-mode journal is refused.
  - Exit: switch rehearsed on a staging institution end to end; live switch executed only after licensing.

### Phase 13: Cutover & contract (M)
- Replace institution onboarding and cutover scripts. The reset/launch scripts were already retired or GUC-gated in Phase 4. Onboarding sets the Shariah mode and creates the ledger chart.
- Migrate or freeze legacy `trader` users and the global `shariah_board` role (moved to institution-scoped scholar roles).
- Remove the legacy `review_submission` fused path and the direct `shariah_decisions` writes.
- Delete the public market code once flags have been off for a full cycle.
- Final `brands` → `instruments` rename once nothing references `brands`.
- Remove the `qeema` legacy key.
- Run a restore drill (including ledger hash-chain verification after restore).
- **Exit criteria:** restore drill RTO is within target; zero references to `brands` remain; no Shariah check bypasses `shariah_gate`; no cash write bypasses `post_journal`.

## 4. Page-by-page matrix

| Route / file | Action | Phase |
|---|---|---|
| src/routes/__root.tsx | modify (noindex meta, institution context provider, SimulatedFundsBanner slot) | 1, 2, 5 |
| src/routes/index.tsx | replace (institution portal) | 1 (strip pricing), 7 |
| market.tsx | remove → /offerings | 1 (flag), 13 delete |
| market_.$slug.tsx | gate → offerings.$id | 1, 8 |
| company.$id.tsx | gate (members-only unit profile) | 1, 2 |
| trade.$symbol.tsx | remove → transfer-window page (DvP) | 1 (flag), 10 |
| shariah.tsx | gate; render only when Shariah mode ≠ disabled; becomes rulings register | 1, 2, 6 |
| legal.terms/privacy/risk/cookies/shariah-disclosures | replace (versioned, DB-backed; Shariah page per mode; simulated-funds clause) | 7 |
| request-access.tsx | modify (SSO, no anon directory) | 1, 3 |
| join.$slug.tsx | gate / institution-scoped | 1, 3 |
| invite.$token.tsx | modify (institution and domain; external scholar invites) | 3 |
| auth.tsx | modify (remove sign-up and Google; then SSO) | 1, 3 |
| auth_.update-password.tsx | keep | — |
| docs.a11y / docs.states | gate (admin only) | 1 |
| unsubscribe.tsx | keep | — |
| robots[.]txt / sitemap[.]xml | modify | 1 |
| src/routes/email/* | modify (bilingual, tenant sender, simulated-funds footer) | 2, 9 |
| src/routes/lovable | inventory and keep | 1 |
| api/instrument-assistant.ts | flag-off / published-only stopgap, then modify | 1, 11 |
| api/public/cron-alerts.ts | gate → lifecycle, rescreen, SLA and reconciliation jobs | 9, 12 |
| api/public/health (new) | new | 0 |
| api/rail-webhook (new) | new (signed rail events; SimulatedRail now) | 5 |
| _authenticated/route.tsx | modify (+ area layouts incl. `_shariah`) | 2, 3 |
| workspace.tsx | modify | 6, 8 |
| company.settings.tsx | split, then modify | 0, 2, 3, 4 |
| company.audit.tsx | modify | 4 |
| company.submit.tsx | modify (Shariah toggle, scholar selection) | 6, 7 |
| company.submissions.tsx | modify (Shariah panel status) | 6 |
| invitations.tsx | keep (domain restriction) | 3 |
| access-requests.tsx | split, then modify | 0, 3 |
| admin.companies.tsx | modify (unit registry) | 2 |
| admin.investors.tsx | split, then modify (cash-adjust card removed → funding approvals) | 0, 3, 4, 5 |
| admin.submissions.tsx | replace (DD workbench) | 6 |
| shariah.review.tsx | modify (scholar review: votes, reasoning, chair records ruling) | 6 |
| admin.email-log.tsx | keep (+ templates) | 9 |
| admin.health.tsx | keep (+ checks: ledger_balanced, recon status) | 4, 5, 8, 12 |
| admin.ops / admin.ops_.$id | modify (retarget smoke) | 8 |
| portfolio.tsx | modify (holdings & entitlements, wallet, banner) | 5, 8, 9 |
| portfolio_.realized.tsx | modify | 9 |
| settings.notifications.tsx | keep / modify | 9 |
| components: app-shell, mode-switcher | modify (Shariah nav from mode) | 2, 3 |
| brand-dashboard, platform-dashboard | replace | 6, 8 |
| instrument-assistant.tsx | modify | 11 |
| market-panels, candlestick, market-data | gate | 1, 10 |
| ui/calendar, ui/chart | modify (locale, RTL, Hijri) | 0 |
| src/components/submission-documents.tsx | modify (signed upload, sha256) | 0, 6 |
| src/components/legal-page.tsx | replace | 7 |
| src/components/motion-reveal.tsx | keep (never on money or ruling figures) | — |
| src/lib/submissions/lifecycle.tsx | modify | 6 |
| src/lib/admin/listing.functions.ts | replace (approve_offering/open_subscription) | 8 |
| src/lib/trading/* (`place-order`, `order-mutations`, `book`, `cash`) | gate/freeze; cash → `post_journal` wrapper; buy-block → `shariah_gate` | 1, 2, 4, 5, 10 |
| src/lib/i18n*, src/lib/format.ts | modify (halalas, shariah.*, ledger.*) | 0, 7 |
| drizzle/ | remove | 0 |
| New: src/lib/money/rail.ts (PaymentRail, SimulatedRail) | new | 5 |
| New: SimulatedFundsBanner ("Simulated funds / أموال تجريبية") | new (static in 1, mode-driven in 5) | 1, 5 |
| New: _admin / _committee / _issuer / _participant / _shariah layouts | new | 3 |
| New: institution settings (incl. Shariah tab) | new | 2 |
| New: maker-checker inbox, institution audit | new | 4 |
| New: wallet & cash statement, admin.ledger explorer, funding/withdrawal console | new | 5 |
| New: DD board, valuation, committee workspace, RFI | new | 6 |
| New: Shariah roster/assignments, scholar inbox & profile, chair panel, rulings register | new | 6 |
| New: disclosure viewer (with ruling reference) | new | 7 |
| New: /offerings, offerings.$id, window admin, allocation console (escrow), cap table, eligibility/KYC admin | new | 3, 8 |
| New: distributions, purification notices, NAV, statements, votes, inbox, scholar rescreen queue | new | 9 |
| New: transfer window / ROFR / settlement report | new | 10 |
| New: reconciliation dashboard & break workflow | new | 12 (M1) |
| New: money-mode switch page (readiness checklist, approvals, cool-off) | new | 12 (M2) |

## 5. Cross-cutting concerns

**Security**
- Server/DB checks are authoritative; layouts exist for UX only.
- SSO plus aal2 MFA, with step-up on approvals, allocation, issuance, rulings, payouts and the money-mode switch; no consumer OAuth providers.
- Fail-closed per-user rate limits on subscribe, download, KYC upload, join, invite, funding and withdrawal requests (Phases 3 and 5).
- KYC documents and signed ruling PDFs in private buckets with signed URLs and access logs.
- Rail webhooks are HMAC-signed with replay protection, even for SimulatedRail.
- Verify CSP, HSTS and frame-ancestors.
- Rotate CRON, service and rail secrets; keep secrets out of `.env`.
- Pen-test before the first real offering, and again before the live-money switch (rail included).

**Audit**
- One hash-chain pattern, used by audit_log, submission_events, cap_table_events, ledger_journals, shariah_rulings, disclosures and assistant_interactions.
- Immutability trigger on each; daily head-hash anchor; `integrity_report` verifies nightly via `ops_run_log` with alerts.
- Ops scripts never bypass immutability except via the migration-role-only GUC.

**Money**
- One writer (`post_journal`); balanced journals; mode-homogeneous; BIGINT halalas.
- Reconciliation blocks payouts on a break.
- The banner shows while simulated.
- The switch is one-way, two-person and cooled-off.
- Never present simulated balances as a monetary claim (counsel-approved copy).

**Shariah**
- One gate (`shariah_gate`); mode per institution; `shariah_required` per offering, frozen after approval.
- Rulings are versioned and insert-only.
- Automation proposes and scholars decide.
- Non-compliance blocks buys and subscriptions, and keeps sells.
- Anchors: AAOIFI GS-1..3, GS-10/11, SS-21, IFSB-10 (Shariah analyst to confirm applicability).

**i18n**
- Counsel-approved glossary that mirrors the namespaces, including shariah.* and ledger.*.
- No "trading/market/listing" wording outside an enabled transfer window.
- Prevailing-language rule; optional Hijri companion dates; Latin digits.
- Money in minor units with currency; amounts in Arabic words for certificates.
- Limited per-institution terminology overrides (Phase 7), never on legal keys.
- Missing keys throw in dev and are reported in prod.

**a11y**
- Patterns for the wizard (focus, error summary), allocation result (polite live region, no animation), committee and scholar voting, and the cap-table and ledger grids (aria-sort, caption).
- The banner is a persistent landmark-level notice: not dismissible, contrast-checked, announced once.
- `MotionReveal` for entrances only; never animate figures.
- RTL and LTR axe runs on every new route via pages.py.

**Testing pyramid**
- Vitest units: formatters, schema, allocation math, nomination scoring, SSE, PaymentRail contract.
- SQL suites in security.sh/extra:
  - tenant isolation generated from pg_policies;
  - maker-checker and audit chain;
  - state machines;
  - supply/escrow and ledger invariants;
  - the Shariah gate mode matrix;
  - allocation properties;
  - concurrency.
- Playwright journeys: two-institution, Shariah on/off, proposal → issuance, refund, distribution, ROFR/DvP.
- Load tests: close, allocation and journal throughput.
- AI golden and red-team sets.

**Observability**
- Structured logs with request id; error tracker; uptime check on /health.
- Alerts on integrity failures, reconciliation breaks, Shariah SLA breaches, cron failures and auth anomalies.
- AI cost dashboard.

**Release process**
- PR → green CI (blocking) → merge the migration file only → apply in Lovable in order → regenerate types → merge the dependent code behind a flag → enable per institution.
- Grant revocations ship only after their authenticated replacements and fixture updates (see Phase 1 release order).
- Rewrites of the Shariah gate and the cash wrapper ship behind flags, with the default-institution golden tests green first.
- Any AGENTS.md invariant change updates AGENTS.md and docs/interface-development-audit.ar.md in the same PR.
- Rollback note and backup per migration; never rewrite history.
- Keep the connected branch in a working state at all times.

**Go-live gates (MVP)**
- Anonymous probe 0 rows; two-institution isolation green; audit chain intact; maker-checker enforced; integrity invariants green.
- Ledger balanced and projection matching, with 10 green reconciliation days.
- Banner visible on every money surface.
- Shariah mode matrix green, with the default institution unchanged.
- Counsel sign-off; pen-test passed; restore procedure documented; assistant cannot reach undisclosed documents.
- **Live money is not an MVP gate.** It requires Phase 12 M2 and a licensed custodian.

## 6. Per-phase team & gates

| Role | Responsibility / gate |
|---|---|
| Analyst | Turns owner decisions into specs and acceptance criteria. **Gate:** the phase cannot start without signed decisions for that phase. |
| Technical (DB architect) | Migrations, RPCs, RLS, the expand/backfill/contract order. **Gate:** `run.sh` green and a migration review checklist (search_path, grants, idempotency, audit in transaction, balanced journals). |
| Code | Server functions and UI. **Gate:** types regenerated, no `any`/Untyped casts, lint blocking. |
| UX | Flows, AR/EN copy, RTL, glossary. **Gate:** a11y suite plus RTL review and glossary conformance (incl. banner and Shariah badges). |
| QA/Security | Test matrices, red team, load tests, pen-test. **Gate:** negative tests for every new table and RPC, plus the anon probe. |
| Legal-governance (in the analyst seat) | Counsel liaison. **Gate:** disclosure, terms, committee rules and the simulated-funds clause signed off (Phases 6, 7, 8, 10, 12). |
| Shariah-governance analyst (new) | Settings defaults, SS-21 thresholds, nomination rules, ruling template, AAOIFI/IFSB mapping. **Gate:** sign-off on the Phase 2 gate matrix, the Phase 6 board and ruling flow and the Phase 9 rescreen/purification; external scholar board review of the ruling template. |
| Treasury/finance analyst (new) | Chart of accounts, journal kinds, fee/VAT legs, reconciliation, readiness checklist. **Gate:** sign-off on Phase 5 (chart and backfill tie-out), Phase 8 (escrow legs), Phase 9 (distributions) and Phase 12 (recon; live-switch readiness). |
| Integrator | Sequencing, Lovable apply log, flags. **Gate:** the migration ledger matches the repo before code is merged. |
| Verifier | Independent re-check of claims and exit criteria. **Gate:** sign-off that the phase Definition of Done (exit criteria) is met. |

| Phase | Expert agents involved |
|---|---|
| 0 | Technical, code, QA, integrator, verifier |
| 1 | QA/security (lead), code, UX (banner), integrator, verifier |
| 2 | Technical (lead), QA, legal (DSR), Shariah analyst (gate matrix), integrator, verifier |
| 3 | Technical, code, UX, QA, legal |
| 4 | Technical, QA (lead), legal, integrator |
| 5 | Technical (lead), treasury analyst, code, QA, UX, integrator, verifier |
| 6 | Every role, including the Shariah analyst |
| 7 | Legal (lead), UX, code, Shariah analyst |
| 8 | Every role, plus load testing and the treasury analyst |
| 9 | Technical, code, UX, legal, Shariah analyst, treasury analyst |
| 10 | Every role |
| 11 | Code, QA red-team, legal |
| 12 | Treasury analyst (lead), technical, QA/security, legal, verifier (M2 also: external counsel, custodian) |
| 13 | Integrator (lead), verifier |

## 7. Risks & mitigations

| Risk | Mitigation |
|---|---|
| Migration applied out of order or not applied (manual Lovable step) | Migration ledger and drift check; code flags; integrator gate |
| Revoking anon breaks public pages and e2e fixtures | Phase 1 release order: flag and authenticated replacements → fixtures → revoke |
| Assistant leaks undisclosed documents before Phase 11 | Phase 1 stopgap flag / published-only filter |
| Live `match_order` diverges from the repo (5 redefinitions) | Function-hash check in `integrity_report`; gate and ledger rewrites start from the 20260926101600 body |
| Tenant backfill breaks RLS for live users | Nullable column → backfill → NOT NULL across separate migrations; two-institution tests before the contract step |
| `shariah_gate` rewrite changes today's behavior | Default institution backfilled to `mandatory`; golden before/after tests on C1–C6; flag-guarded rollout |
| Issuer opts out of Shariah review after approval (optional mode) | `shariah_required` frozen by guard trigger after approval; mode changes need maker-checker |
| Scholar conflict of interest or captured panel | COI declarations, auto-nomination filters, independent majority, rotation and repeat-pairing penalty, recusal with a reserve, admin override only via maker-checker |
| Ruling tampering or silent revision | Insert-only versioned rulings, hash chain, signed PDF sha256 embedded in the disclosure |
| Rescreen automation issues de-facto rulings | Automation only proposes; ruling requires a scholar vote and quorum |
| RESTRICT FKs block PDPL erasure | `dsr_erase_user` pseudonymization ships with or before `fin_fk_restrict` |
| Immutability triggers break reset/launch scripts | Retire or GUC-gate scripts in Phase 4 before triggers land |
| Ledger backfill does not tie out to legacy balances | Per-user old = new invariant in the backfill migration; treasury sign-off; wrapper keeps `post_cash_movement` signature |
| Unbalanced or double-posted journals | `post_journal` single writer, Σ = 0 check, idempotency keys, deterministic lock order, nightly `ledger_balanced` |
| Simulated balances mistaken for real money | Persistent "Simulated funds / أموال تجريبية" banner, PDF watermark, terms clause, counsel copy review |
| **Holding real client money without a licence (KSA)** | Live mode requires a licensed custodian (bank/PSP under CMA/SAMA rules) holding the real escrow; the platform ledger only mirrors it. The M2 readiness checklist blocks the switch without the contract, legal opinion, AML and 30 days of green reconciliation |
| Accidental or premature switch to live | Two admins, cool-off, readiness checklist, no switch back, step-up MFA |
| Reconciliation breaks go unnoticed while paying out | Open break blocks payouts, withdrawals and finalize; alerts |
| DvP leg mismatch (units without cash or cash without units) | Single-transaction settlement with a `dvp_settlements` link; integrity check |
| Simulated holdings become legal holdings | Archive to `legacy_positions`; backfill only after decision 11 |
| Renaming `brands` breaks types and code | View first; rename last (Phase 13) |
| `ADD VALUE` enum inside a transaction | Separate migration files (incl. ledger and Shariah enums) |
| 16 KB offering_details cap | Disclosure content moves to its own tables |
| Regulatory misrepresentation (public "trading" wording) | Phase 1 lockdown; copy rewrite; counsel review |
| Allocation disputes | Deterministic, hashed, replayable runs; preview equals final; maker-checker |
| Confidential PDFs sent to an external model | Only published disclosures/rulings; per-tenant switch; DPA |
| Lovable concurrent edits to large files | Split admin.investors (1,083 lines), company.settings and access-requests in Phase 0 |
| Stale line references | Re-verify at Phase 0 kickoff |
| Leavers who still hold units | Leaver policy decision; freeze as holder, remove as reviewer/scholar |
| Scope and timeline creep | MVP cut at Phase 8 + 12 M1 (≈ 10–11 months); Phases 9–10 come after launch; live money not time-boxed; full scope 15–17 months |

**Effort and timeline (v2)**

| Phase | Size | Duration | Runs alongside |
|---|---|---|---|
| 0 Foundations | S–M | 2–3 wks | 1 |
| 1 Private lockdown | M | 2 wks | 0 |
| 2 Tenancy + Shariah settings & gate | XL | 5–7 wks | — |
| 3 Identity, roles, eligibility | L | 4 wks | 4 |
| 4 Audit & maker-checker | M–L | 3 wks | 3 |
| 5 Ledger core | L | 4–5 wks | 6, 12-M1 |
| 6 DD, valuation, committee + Shariah board | XL | 7–8 wks | 5 |
| 7 Disclosure & legal | L | 3 wks | tail of 6 |
| 8 Offering, escrow, allocation, cap table (MVP) | XL | 8–9 wks | 12-M1 |
| 12-M1 Reconciliation & controls | M | 3 wks | 6–8 |
| 9 Post-issuance, distributions, rescreen/purification | L | 6 wks | 11 |
| 10 Transfer windows, ROFR, DvP | XL | 6–7 wks | — |
| 11 AI re-platform | M–L | 3 wks | 9 |
| 12-M2 Live-money switch | M | 2–3 wks build; execution gated on licensing | — |
| 13 Cutover & contract | M | 2–3 wks | — |

Serial MVP sum (0–8): about 38–46 weeks plus M1 overlap. **MVP ≈ 10–11 months** with overlaps. **Full scope ≈ 15–17 months.** v1 was 8–9 and 12–14 months; the increase comes from Phase 5 (ledger core), the Shariah board in Phase 6, the Phase 2 gate work, DvP and M2.

## 8. Owner decisions

**Resolved**
- **R1 (was #4) Shariah: RESOLVED.** Shariah is **optional per institution**, with mode `disabled | optional | mandatory`.
  - Per-offering `shariah_required`, with no opt-out after approval.
  - A professional scholar roster with verified qualifications, expertise, availability and COI declarations.
  - A nomination engine with three paths: issuer-select (confirmed by the secretary), auto-nominate (filtered and scored, independent majority, expert chair) and admin override with maker-checker.
  - Panels with quorum and a reserve on recusal; votes with AR/EN reasoning.
  - Versioned insert-only rulings (fatwa, dissent, purification ratio, screening snapshot, valid_until, signed PDF).
  - A rescreen job, where automation proposes and scholars decide.
  - Non-compliance blocks buys and subscriptions and keeps sells, with purification notices.
  - A single `shariah_gate()`.
  - The default institution is backfilled to `mandatory`.

  *Residual parameters (non-blocking; owned by the Shariah analyst):* default panel size, quorum and decision rule; SS-21 thresholds; rescreen interval; ruling visibility (members vs eligible investors); internal vs external board composition.
- **R2 (was #9) Money: RESOLVED.** Cash is **simulated but on a production-grade double-entry ledger**.
  - Accounts, journals and entries in BIGINT halalas, append-only, with the `post_journal` single writer.
  - Escrow through hold and escrow accounts, plus allocation, refund and issuer legs with fees and VAT.
  - A `PaymentRail` interface with `SimulatedRail` now; a future licensed KSA PSP or bank (virtual IBAN, SARIE, SADAD).
  - Distributions and DvP posted as journals.
  - Daily reconciliation that blocks payouts on a break.
  - A per-institution `money_mode` switch from simulated to live, with a readiness checklist, two admins and a cool-off. There is **no switch back**: simulated balances are closed out and live starts at 0.
  - A "Simulated funds / أموال تجريبية" banner.

  *Residual parameters:* which custodian/PSP and when; fee and VAT schedule; withdrawal limits; whether payroll deduction is a future rail.

**Still needed (renumbered)**
1. Single institution per deployment, or multi-institution SaaS? This decides whether `institution_id` is everywhere or only in config. The roadmap assumes it is everywhere.
2. Identity: institution SSO (SAML or OIDC, and which IdP) with a domain allowlist, or invite-only password login? Do external committee members and external scholars get accounts?
3. Eligible participant categories (staff, faculty, students, alumni, funds), caps per category (absolute SAR, % of offering, % of salary), and the KYC verifier (HR, internal, or a provider). *Still open; implemented as configurable per-institution settings with placeholder defaults, see `phase-3-eligibility-settings.md`.*
4. Committee composition, quorum, threshold, chair casting vote, recusal rules. Which non-Shariah DD streams are mandatory?
5. Maker-checker scope: which actions need two persons, and who are the checkers?
6. Valuer: internal finance or independent? Is the valuation binding on the price? What is the NAV/valuation policy per instrument type?
7. Required disclosure contents, governing law and forum, the counsel who signs off, the prevailing language, and whether Hijri dates are shown as primary or secondary.
8. Min raise: all-or-nothing or a floor? Allocation method: pro-rata, priority tiers, or first-come?
9. Share classes and voting rights in v1? Lockups per class or per lot? Fractional fund units?
10. Secondary market: are transfer windows needed at launch? Frequency, pricing (fixed, NAV, call auction or bilateral), ROFR beneficiaries, order and exercise period?
11. Fate of the continuous order book and simulated positions:
    - delete, archive to `legacy_positions` (default), or keep behind a demo flag?
    - may any simulated holding seed the cap table?
    - what happens to legacy `trader` users at cutover?

    Simulated cash balances follow R2: an opening-journal backfill now, and a close-out at the live switch.
12. Can unit members invest in their own unit's offering? Can a person hold several unit roles?
13. Retention of KYC documents, audit, statements, rulings, ledger and AI records; data residency (Supabase region, AI provider); audit anchoring target; erasure-by-pseudonymization acceptable under PDPL?
14. Platform operator access to institution data: break-glass with audit, or none.
15. AI assistant questions:
    - Should it exist during the subscription window?
    - Disable it entirely, or limit it to published documents until Phase 11?
    - May it read confidential PDFs?
    - Should committee and issuer helpers be built?
    - Store full Q&A text or hashes?
    - Who sets the budget and model?
16. Product name, rebrand and white-label approach; does anything stay public beyond landing and legal?
17. Keep `brand` as an asset class?
18. Statement cadence, Zakat reporting (purification is covered by R1), and whether email-only notification channels are enough.

Key source anchors:
- /home/user/value-trade/supabase/migrations/20261008030000_offerings_all_classes_and_security_review.sql (latest guard and publish definitions; the public RPC approvals; latest migration in repo)
- /home/user/value-trade/supabase/migrations/20260926101600_fixer_market_rules.sql (live `match_order`)
- /home/user/value-trade/supabase/migrations/20260926100600_engine_money_fixes.sql and 20260926100900_money_execute_allowlist.sql (`post_cash_movement`, money allowlist; base for the Phase 5 wrapper)
- /home/user/value-trade/supabase/migrations/20260926101000_submission_lifecycle.sql (`review_submission`; split in Phase 6)
- /home/user/value-trade/supabase/migrations/20260924100400_governance_lockdown.sql (audit append-only by policy)
- /home/user/value-trade/supabase/migrations/20260708090828_*.sql (line 72: anon grant on `shariah_decisions`)
- /home/user/value-trade/src/routes/_authenticated/route.tsx
- /home/user/value-trade/src/routes/_authenticated/admin.investors.tsx (1,083 lines)
- /home/user/value-trade/src/lib/assistant/instrument-assistant.server.ts
- /home/user/value-trade/supabase/tests/security.sh
- /home/user/value-trade/supabase/ops/go_live_reset.sql
- /home/user/value-trade/AGENTS.md and /home/user/value-trade/docs/interface-development-audit.ar.md
- Concept sources: scratchpad/concepts/shariah-governance-v1.md, scratchpad/concepts/cash-ledger-v1.md
