# Internal "Private IPO" Platform: Integrated Production Roadmap (value-trade)

## 1. Executive summary

**Current maturity.** The codebase is a well-hardened **public, continuous-market simulator**:
- 58 migrations, with SECURITY DEFINER RPCs on execute allowlists.
- Fail-closed rate limits, CSP, cron HMAC and stable error codes.
- An append-only `audit_log`, enforced by policy only.
- A CI db-security suite that rebuilds every migration on PG16. The extra suites are sourced by security.sh, so they already gate merges.
- E2E and a11y workflows, and AR/EN key parity enforced by the type system (about 1,444 keys; unverified figure).
- Good invitation lifecycle and cent-exact realized P&L.

**Domain fit for the target is low (about 15–20%).** None of the following exist: institution tenant, eligibility/KYC, multi-stream due diligence, valuation, committee/recusal, maker-checker, versioned disclosure, offering/subscription/escrow/allocation, event-sourced cap table, share classes or lockups, post-issuance (distributions, NAV, votes, statements), transfer windows or ROFR.

The parts that do exist actively contradict the vision:
- Anonymous `public_*` RPCs and anon grants on `brands` and `shariah_decisions`.
- A public trade desk, and a sitemap that lists every instrument.
- Open signup, including consumer Google OAuth.
- Shariah hard-wired as the only gate, including in `set_instrument_published` and in navigation.
- Single-admin `issue_units` with no cash, no supply cap and audit written outside the transaction.
- Simulated cash, and `ON DELETE CASCADE` on financial tables.
- An investor assistant whose service-role read sends every submission document, including undisclosed ones, to the model.

**Distance to production.** 12 phases (0–11). Serial sum of MVP Phases 0–7 is about 32–40 weeks. **MVP ≈ 8–9 months with Phases 3∥4 and 6 overlapped; full scope 12–14 months** for a squad of 4–6, assuming owner decisions arrive on time. The critical path is: migration ledger → lockdown → tenant → roles/eligibility → audit and maker-checker → DD/committee → disclosure → offering/allocation → cap table → go-live gates. Post-issuance and transfer windows ship after a first "primary-only" launch.

**Recommended MVP cut (Phases 0–7).** Covers proposal → DD → valuation → committee → disclosure → subscription → allocation → issuance to the cap table, all private, behind SSO/MFA, using a ledger-only escrow. Distributions, NAV, votes and transfer windows follow in Phases 8–9.

**Verification note.** Unverified figures in this document: "1,444-key parity", "Shariah granted three times (20260708090828:72, 20260924100100:72, 20260925100000:446)" (only the first is spot-checked) and the `toLocale*` line numbers. **Line references to be re-verified at Phase 0 kickoff.**

## 2. Target architecture & data model

**Principles**
- Additive only: expand → backfill → contract.
- Every business table carries `institution_id`.
- All state transitions go through SECURITY DEFINER RPCs with `search_path` pinned, EXECUTE granted to service_role only, an idempotency key, and the audit row written in the same transaction.
- Append-only, hash-chained ledgers for audit, cap table, escrow and disclosures.
- `brands` is kept and wrapped (view `instruments`); the rename is the very last step.
- Asset classes come from `asset-classes.ts` only. A DB `asset_classes` reference table or CHECK must match it, verified by a parity test, and the hard-coded `NOT IN (...)` in `set_instrument_published` is removed.
- Offering fields come from `offering-schema.ts` only. Approved terms are copied into typed `offerings` columns and an immutable disclosure version, which avoids the 16 KB jsonb cap.
- User deletion is pseudonymization (never a hard delete of rows referenced by financial records), compatible with RESTRICT FKs and PDPL erasure.

**New tables, by module**

| Module | Tables |
|---|---|
| Tenancy | `institutions` (bilingual name, `settings` jsonb: enabled DD streams incl. optional Shariah, allowed email domains, SSO, AI opt-in, Hijri display, budgets, email sender), `institution_members` (`institution_role` enum), `role_permissions` matrix, `institution_terminology_overrides`; `profiles` extended with email, institution_id, IdP subject and bilingual name; `companies` gains `institution_id`, `unit_type` (lab/spin_out/internal_company/fund) and legal fields, and `plan` is deprecated |
| Identity/eligibility | `investor_profiles` (category, kyc_status, kyc_expires_at, verified_by), `eligibility_rules` (versioned), `investor_limits`, `conflict_declarations`, `kyc_documents` (private bucket) |
| Governance | `pending_actions` (maker, checker ≠ maker, payload_hash, expiry), `audit_log` + `prev_hash`/`row_hash`/`institution_id` + immutability trigger, `schema_migrations_applied` ledger |
| Diligence | `review_streams`, `review_tasks`, `review_findings`, `rfi_threads`, `submission_events` (hash-chained), `valuations` |
| Committee | `committees`, `committee_members`, `committee_meetings`, `committee_votes`, plus a quorum rule; DB functions `can_review()` and `approve_offering()` |
| Disclosure/legal | `disclosure_versions` (version, lang, content, sha256, approved_by, effective_at, immutable), `disclosure_documents`, `investor_acknowledgements`, `legal_documents`, `user_acceptances`, `consent_records`, `dsr_requests` |
| Primary issuance | `offerings` (status enum and transition function, window, min/max raise, price, per-investor min/max, allocation_method, disclosure_version_id), `subscriptions` (idempotency_key, ack_version), `escrow_ledger` (double-entry), `allocation_runs`, `allocations`, `issuance_batches` |
| Cap table | `share_classes` (rights, votes, transferable, decimals, authorized_units), `cap_table_events` (issue/transfer/redeem/lock/unlock/corporate_action, hash-chained), `cap_table_lots` (locked_until), `legacy_positions` (archive of simulated holdings); `positions` becomes a projection and gains an `instrument_id` FK |
| Post-issuance | `distribution_events`, `distribution_entitlements`, `instrument_valuations` (NAV), `statements`, `corporate_actions`, `resolutions`, `ballots`, `exit_events`, `notifications` (in-app inbox) |
| Secondary | `transfer_windows`, `transfer_requests`, `rofr_offers`, `window_clearing_runs` |
| AI | `assistant_interactions` (append-only) |

```mermaid
erDiagram
  institutions ||--o{ institution_members : has
  institutions ||--o{ companies : owns
  companies ||--o{ product_submissions : proposes
  product_submissions ||--o{ review_tasks : DD
  product_submissions ||--o{ valuations : values
  product_submissions ||--|| offerings : becomes
  committees ||--o{ committee_votes : casts
  offerings ||--o{ disclosure_versions : discloses
  offerings ||--o{ subscriptions : receives
  subscriptions ||--o{ escrow_ledger : holds
  offerings ||--o{ allocation_runs : allocates
  allocation_runs ||--o{ cap_table_events : issues
  share_classes ||--o{ cap_table_events : classifies
  cap_table_events }o--|| positions : projects
  investor_profiles ||--o{ subscriptions : eligible
  instruments ||--o{ transfer_windows : opens
  transfer_windows ||--o{ rofr_offers : offers
```

## 3. Phases

**Rules that apply to every phase**
- Each migration is a new forward file with a descriptive name, applied in Lovable byte-for-byte and in filename order.
- It is recorded in `schema_migrations_applied`.
- `types.ts` is regenerated after the apply, and the `Untyped`/any casts are removed.
- Code that calls a new RPC ships only after its migration is confirmed applied. Use feature flags in `ops_settings`.
- `ALTER TYPE ... ADD VALUE` goes in its own migration.
- No editing of applied migrations, and no history rewrite or force push.
- `run.sh` must pass for every migration.
- Any change to an AGENTS.md invariant updates AGENTS.md and docs/interface-development-audit.ar.md in the same PR (expected in Phases 0, 1, 7 and 10: asset-class reference table, assistant stopgap, offering fields moving to typed columns, assistant document sources).

### Phase 0: Foundations & hygiene (S–M, 2–3 wks, no dependencies)
- **Goal:** a safe pipeline for everything that follows.
- **Scope:**
  - Migration ledger and drift check; deployed `match_order` and other function-definition hashes added to `integrity_report`. Gaps: "Migration hygiene", "No drift test".
  - Make ESLint and lint:a11y blocking; add a nightly a11y run on main.
  - Port the cross-tenant RLS vitest to the local stack or SQL ("Cross-tenant RLS vitest is skipped in CI").
  - Remove or quarantine `drizzle/`.
  - Single source modules for role enums and asset classes, with DB parity tests ("Role enums duplicated", "Asset class list duplicated").
  - i18n parity test (empty, identical and placeholder mismatches); `t(key, params)` with ICU-lite and Arabic plurals.
  - Missing-key handling: dev throws, prod logs to the error tracker ("Missing translations fail silently").
  - Unified date/money formatters, plus a lint rule that bans bare `toLocale*` (fix company.submissions:172, admin.submissions:227, submission-documents:158, invitation.tsx:40, calendar.tsx:35 and 157; line numbers unverified).
  - Split admin.investors.tsx (1,083 lines), company.settings and access-requests into subcomponents before Phase 3 touches them.
  - submission-documents: begin signed upload and sha256 capture (completed in Phase 5).
  - Structured logs with request id, an error tracker with PII scrubbing, and `/api/public/health`.
  - Confirm PITR and document RPO/RTO.
  - Glossary expanded to about 60 terms with counsel sign-off pending.
  - Re-verify every line reference in this roadmap.
- **Migrations:** `20261201_000_migration_ledger.sql`.
- **Exit criteria:** CI is fully blocking; drift is reported; formatters are unified; parity tests are green; missing keys throw in dev; the three large files are split.

### Phase 1: Private lockdown (M, 2 wks; depends on Phase 0's migration ledger — can start in parallel with Phase 0 but cannot exit before it; tenant-scoped replacements come in Phase 2)
- **Goal:** nothing reaches the public.
- **Scope:**
  - Revoke anon on every `public_*` RPC, `search_companies_public`, `get_company_by_slug_public`, `shariah_decisions` (granted at 20260708090828:72; also reportedly at 20260924100100:72 and 20260925100000:446, unverified) and the `brands_public_read_published` policy. Gaps: "Public and anon market exposure", "anon-granted public_* RPCs", "Public SECURITY-APPROVED RPCs".
  - Feature flag `private_mode` that hides the public market routes and nav.
  - **Release order:** (1) ship the `private_mode` flag and the authenticated replacements for the `brands` read and the `public_*` reads, then turn the flag on; (2) update the e2e/a11y fixtures that browse anonymously; (3) only then apply `20261205_000_revoke_anon_market.sql`. Before dropping `brands_public_read_published`, confirm an authenticated SELECT policy exists, so signed-in users keep read access.
  - **Assistant stopgap:** the `/api/instrument-assistant` endpoint is disabled by an `ops_settings` flag, or limited to documents of published instruments only, until Phase 10. Update the AGENTS.md assistant rule in the same PR. Remove the assistant mount from `market_.$slug.tsx:189`.
  - robots: Disallow everything except `/` and `/legal`. Sitemap: landing and legal only. X-Robots-Tag noindex and noindex meta in `__root.tsx`.
  - Gate `docs.*`.
  - Disable open signup and the Google OAuth provider in Supabase Auth, and remove the sign-up and Google buttons from auth.tsx; invite-only until SSO arrives ("Open self-signup").
  - Gate trading entry points (`place-order`, `order-mutations`, `book`, `cash`) behind `private_mode`.
  - Inventory every `src/routes/api/**` route and every Supabase edge function (and the `src/routes/lovable` directory), recorded in docs/interface-development-audit.ar.md ("Public API routes not inventoried").
  - Add a temporary authenticated `/offerings` placeholder.
- **Migrations:** `20261205_000_revoke_anon_market.sql` (applied last, per release order).
- **Tests:** security.sh asserts anon gets permission-denied or zero rows for every function and table; authenticated users still read `brands`; e2e checks that anonymous users are redirected; Google sign-in and sign-up are absent.
- **Exit criteria:** an automated anonymous probe reads 0 rows; the SSR HTML has no instrument names; the assistant cannot send any unpublished document; API inventory recorded; Phase 0 ledger in place.

### Phase 2: Institution tenancy (XL, 4–6 wks, dependency: Phase 0)
- **Goal:** add the tenant root.
- **Scope:**
  - "No institution tenant layer above companies" (all panels).
  - "profiles table has no institution, eligibility or email"; fix the N+1 `getUserById` via profiles.
  - "SaaS residue" (`unit_type` replaces `plan`).
  - "Missing referential integrity on symbol text" (`instrument_id` FK, NOT VALID then VALIDATE).
  - Change financial-table `ON DELETE CASCADE` to RESTRICT ("Financial records cascade-deleted").
  - Deleting a user becomes pseudonymization (profile PII scrubbed, auth user disabled) through a `dsr_erase_user` RPC. This must ship with or before `fin_fk_restrict`; Phase 6 DSR builds on it.
  - Email infrastructure is tenant-aware (per-institution sender and templates), with legal-notice delivery guarantees: logged and re-sendable ("Email infra not tenant-aware").
  - Institution settings page (new).
- **Migrations, in order:**
  1. `..._institutions.sql` (institutions, institution_members, helpers `is_institution_member` and `has_institution_role`, SECURITY DEFINER, granted to authenticated)
  2. `..._institution_id_nullable.sql` (on companies, brands, submissions, orders, trades, positions, portfolios, cash_ledger, audit_log, documents, invitations, access_requests)
  3. `..._backfill_seed_institution_not_null.sql`
  4. `..._rls_institution_scope.sql` (rewrite policies; institution_id indexes)
  5. `..._profiles_extend.sql`
  6. `..._instrument_fk.sql`
  7. `..._dsr_erase_user.sql`
  8. `..._fin_fk_restrict.sql`
  9. `instruments` view over `brands`
- **Pages:** `__root.tsx` and `_authenticated/route.tsx` gain an institution context provider; admin.companies becomes the unit registry; company.settings; workspace; access-requests scoped to the institution; mode-switcher; institution settings; `src/routes/email/*` tenant sender.
- **Tests:** a two-institution security.sh matrix (SELECT/UPDATE/DELETE/RPC) generated from `pg_policies`; deleting a user with financial history pseudonymizes rather than fails.
- **Exit criteria:** no cross-tenant leakage on any table or RPC; `dsr_erase_user` works under RESTRICT FKs; emails use the tenant sender and are logged.

### Phase 3: Identity, roles, eligibility (L, 4 wks, dependency: Phase 2)
- **Scope:**
  - "Role model is market/SaaS-shaped". `institution_role` and `unit_role` enums are created in their own migrations. The `role_permissions` matrix table (a prerequisite for Phase 4), multiple roles per membership, and deprecation of `trader` and `brand_manager`.
  - "No investor eligibility / KYC / caps model": investor_profiles, eligibility_rules, limits and `is_eligible(user, offering)`.
  - "Conflict-of-interest / recusal not modeled" (declarations only).
  - SSO via OIDC/SAML with a domain allowlist; password login only for invited external committee members.
  - MFA with an aal2 check in server middleware for privileged roles.
  - Area layout routes `_admin`, `_committee`, `_issuer`, `_participant` with beforeLoad role checks and 403 states, plus an idle timeout. Gaps: "Auth guard is client-only", "Admin, Shariah and company routes are flat".
  - Nav built from a capability map (fixes the duplicate `/access-requests` and the unguarded admin links).
  - Admin investor search: prefix and name search over `profiles`, server-paginated ("Admin investor lookup by exact e-mail only").
  - Per-user fail-closed rate limits extended to invite, join, KYC upload and download ("Rate limits cover public writes and the assistant only").
  - Recertification, deprovisioning and the leaver policy.
  - Request-access becomes an SSO-authenticated request to join a unit or become eligible.
- **Pages:** auth.tsx, request-access, join.$slug, invite.$token (domain check), admin.investors split into Participants/Eligibility/KYC/Caps tabs (ReferencePrice and Listing cards removed), app-shell, roles.functions, role-labels.
- **Tests:** RBAC matrix covering every server function × role; aal1 is refused on privileged RPCs; eligibility rejection codes NOT_ELIGIBLE, KYC_EXPIRED, CAP_EXCEEDED; rate-limit tests per endpoint.
- **Exit criteria:** SSO and MFA are live; an eligibility check is callable from the DB; investor search paginated; rate limits fail closed.

### Phase 4: Audit integrity & maker-checker (M–L, 3 wks; dependencies: Phase 2; the `role_permissions` matrix from Phase 3 must be applied first; routing eligibility actions through maker-checker lands after Phase 3)
- **Scope:**
  - Audit hash chain per institution, plus a BEFORE UPDATE/DELETE trigger that raises even for service_role, on `audit_log` and `shariah_decision_audit`. Gaps: "Audit is application-written", "append-only not enforced at DB level". Do **not** re-revoke authenticated INSERT; that is already done.
  - The chain is seeded only after the Phase 2 `institution_id` backfill on `audit_log` has completed. Genesis `prev_hash` is computed per institution over existing rows, in `id` order, in the same migration that installs the immutability trigger.
  - DB triggers that capture membership and role changes.
  - Move JS `writeAudit` calls into RPCs: issueUnits, adjustCash, setTraderRole, addCompanyMember.
  - `pending_actions` plus `execute_pending_action` (checker ≠ maker, role check, payload hash). Route role grants, unit creation, committee composition, cash adjustments, eligibility (after Phase 3) and issuance through it.
  - Gate `issue_units` and `adjustCash` as break-glass only, behind maker-checker.
  - Idempotency keys on `post_cash_movement` and `match_order`.
  - Before append-only triggers land on `cash_ledger`, `trades` and `unit_issuances`, either retire `supabase/ops/go_live_reset.sql` and `launch_bundle` or rewrite them to use a session-scoped bypass GUC that only the migration role can set. Do not wait for Phase 11.
  - Append-only on `cash_ledger`, `trades` and `unit_issuances`.
  - `integrity_report` gains an `audit_chain_intact` check, with the daily head hash exported.
- **Pages:** new maker-checker inbox; company.audit and an institution audit view with server pagination and signed export; auditor role.
- **Tests:** self-approval refused; tampering detected; retried requests do not double-post; reset scripts still run (or are retired).
- **Exit criteria:** self-approval is refused in SQL; a tampered row is flagged by `integrity_report`; every privileged JS `writeAudit` call has been removed.

### Phase 5: Proposal, DD, valuation, committee (XL, 6 wks, dependencies: Phases 3 and 4)
- **Scope:**
  - "Only one review gate (Shariah)" and "Shariah is the only review gate": `review_streams` configured per institution, with Shariah as an optional stream and `shariah_decisions` mapped through a view.
  - Nav and route labels for Shariah come from the institution's enabled streams. Remove the hard-coded Shariah nav items ("Shariah wording is hard-wired in navigation").
  - "No valuation stage".
  - "No committee approval, quorum, voting or recusal".
  - "Status columns are free text": an enum plus `transition_offering()` as the single writer.
  - "No draft, withdraw, amend or resubmit flow".
  - "Offering schema is too thin" and "Weak validation": sections, field kinds and cross-field rules in `offering-schema.ts`.
  - "Document handling is not production grade": signed direct upload, magic bytes, AV scan, document type, sha256, no deletes after submission, access logging.
  - "No reviewer-company Q&A".
  - "Review queue is capped": pagination, assignment, SLA.
  - `submission_events` hash-chained timeline.
  - Replace the gate in `set_instrument_published` with "all required streams cleared".
  - New migrations must build on the **20261008030000** versions of `product_submissions_guard` and `set_instrument_published`.
- **Pages:**
  - company.submit: drafts, documents step, schema-driven sections.
  - company.submissions: stream progress, RFIs, versions.
  - admin.submissions is replaced by a DD workbench and queue.
  - shariah.review becomes the stream page.
  - New: valuation page, committee workspace, lifecycle.tsx stages.
  - Admin asset filter generated from ASSET_CLASSES, which adds the missing `fund`.
- **Tests:** pgTAP/SQL coverage of transitions (allowed and refused), recusal excluded from quorum, institution configuration with Shariah off.
- **Exit criteria:** every transition is covered by pgTAP (allowed and refused); an institution with Shariah off can publish; recusal is excluded from quorum; no hard-coded Shariah nav remains.

### Phase 6: Disclosure & legal (L, 3 wks, dependency: Phase 5; may overlap Phase 5's tail)
- **Scope:**
  - "Disclosure is not versioned or immutable".
  - "No bilingual legal text model", including the rule on which language prevails.
  - "Legal pages are static" becomes `legal_documents` plus acceptances.
  - PDPL consent and DSR ("PDPL is policy text only"), building on `dsr_erase_user` from Phase 2.
  - Landing rewrite as the institution portal: no pricing, Shariah presented as optional ("Landing copy sells a public SaaS", "Copy is written for a public trading platform").
  - Vocabulary namespaces offering.*, dd.*, committee.*, etc.; formatter locale updates.
  - Per-institution terminology overrides table, which cannot override legal keys.
- **Pages:** index.tsx, legal.*, legal-page.tsx (replaced), a disclosure viewer with side-by-side AR/EN and a version diff.
- **Exit criteria:** counsel sign-off on terms, risk, disclosure template and glossary; overrides rejected on legal keys.

### Phase 7: Offering, subscription, escrow, allocation, issuance, cap table (XL, 8 wks, dependencies: Phases 3–6) — MVP launch
- **Scope:**
  - "No offering, round, subscription, allocation or escrow model".
  - "Issuance is not capped" (`authorized_units` per class).
  - "Primary issuance has no payment/escrow/min-raise": double-entry `escrow_ledger`, new cash kinds, `ops_settings` flag disabling the opening balance.
  - "No allocation engine": deterministic pro-rata with floor to whole units, largest remainder then timestamp, caps; inputs and hash stored; preview, then maker-checker finalize.
  - "Positions are a mutable snapshot": `cap_table_events` hash-chained with a positions projection.
  - "No share classes, lockups or transfer restrictions"; integer vs decimal precision per class.
  - "Offering terms not frozen"; offering fields move to typed columns (AGENTS.md updated).
  - "Listing means public visibility": `approve_listing` (listing.functions.ts) is replaced by `approve_offering` then `open_subscription`.
  - `listListingHolders` replaced by a pre-offering cap-table seed.
  - Cap-table seed: backfill only after owner decision 13 is signed. By default, simulated positions are archived to `legacy_positions` and are not carried into `cap_table_events`.
  - Subscription window enforced by the DB clock.
  - Allocation and refund notices in both languages.
  - Holder documents: allocation notice, AR/EN unit certificate with the amount in Arabic words ("No holder-facing documents").
  - `integrity_report` gains: holdings = issued − redeemed, allocations ≤ offered, escrow = pending subscriptions.
  - Portfolio becomes holdings & entitlements; trading widgets gated ("Portfolio is framed as a trading account", "Lockups not shown").
  - Valuation marks with nav/valuation sources.
- **Migrations, in order:** share_classes → offerings and status machine → subscriptions → escrow_ledger plus cash kinds → allocation_runs/allocations → cap_table_events/lots plus `legacy_positions` archive (projection backfill from positions/unit_issuances only if decision 13 so directs) → issuance_batches/finalize RPC → integrity additions.
- **Pages (new):**
  - `/offerings` and `offerings.$id` (participant: disclosure ack, subscribe/amend/withdraw)
  - `admin.offerings.$id` (window admin)
  - `.allocation` (allocation console)
  - `company.cap-table`
- **Pages (modified):** portfolio, workspace / brand-dashboard / platform-dashboard become the pipeline and operations dashboards.
- **Tests:**
  - Property tests: Σalloc ≤ max, no investor above their request, deterministic replay.
  - Min-raise refunds.
  - Concurrency: subscribe during close, lock order user → symbol → offering.
  - Load test with 5k subscribers.
  - Projection equals ledger.
  - No simulated position appears in `cap_table_events` without decision 13.
  - E2E: proposal → issuance.
- **Exit criteria:** pen-test passed and the go-live gates in §5 met.

### Phase 8: Post-issuance (L, 5 wks, dependency: Phase 7)
- **Scope:**
  - Distributions with record-date entitlements, purification %, maker-checker payout.
  - NAV/valuation register.
  - Statements as immutable, hashed AR/EN PDFs.
  - Corporate actions (realized.ts gains a `corporate_action` FillSource).
  - Resolutions/votes weighted by class, with recusal.
  - In-app notifications inbox; lifecycle email templates; remove the hardcoded URL at position-notify.server.ts:25.
  - Bilingual AR/EN emails for every lifecycle template, with a parity test ("Bilingual emails").
  - Price alerts replaced by event notifications; cron-alerts repurposed.
  - Realized P&L uses incremental or cached computation; replace polling with realtime (low-severity "Realized P&L recomputed", "Polling UI"; may be marked accepted debt if time-boxed out).
  - Zakat summary as an optional feature.
  - Exit events.
- **Pages:** portfolio_.realized, settings.notifications, admin.email-log templates, `src/routes/email/*`; new distributions, NAV, statements and votes pages.
- **Exit criteria:** entitlements reconcile to the cap table at the record date; statements hash-verified; email template parity test green.

### Phase 9: Transfer windows & ROFR (XL, 6 wks, dependencies: Phases 7 and 8)
- **Scope:**
  - "Continuous public order book contradicts...": `match_order` gated behind an open window, then retired. The atomic posting core is reused.
  - "No ROFR mechanism".
  - "No lockups or transfer restrictions on sell".
  - Market constants moved into configuration ("Market rules hard-coded").
  - Window terms and ROFR notices with acknowledgement.
- **Pages:** trade.$symbol is replaced by an authenticated transfer-window page; order-mutations frozen during ROFR; book.functions limited to indications for eligible users only.
- **Exit criteria:** `match_order` is unreachable outside an open window; ROFR exercise is tested end to end.

### Phase 10: AI assistant re-platform (M–L, 3 wks, dependencies: Phases 6 and 7; may run in parallel with Phase 8)
- **Scope:**
  - "Service-role read sends every submission document" becomes published disclosure documents only (replaces the Phase 1 stopgap; AGENTS.md updated).
  - "No tenant scoping or eligibility check" (return 404 rather than 403).
  - "Context built from market data" becomes the offering context builder.
  - Prompt-injection delimiting; sanitize `prospectus_url` and file names.
  - `assistant_interactions` audit table.
  - Charge quota only after resolution; per-tenant budget; `max_output_tokens`; timeout and empty-stream fallback; model id in config; drop the unused `encrypted_content`.
  - Parallel and cached PDFs; body size limit.
  - Markdown with citations.
  - Per-tenant switch to turn document attachment off and a DPA record.
  - Optional issuer and reviewer helpers, gated by role and recusal.
- **Tests:** unit tests, SSE parser, red-team suite, AR/EN golden set.
- **Exit criteria:** red-team suite passes; no undisclosed document reaches the model (asserted by test).

### Phase 11: Cutover & contract (M)
- Replace institution onboarding and cutover scripts (the reset/launch scripts were already retired or GUC-gated in Phase 4).
- Migrate or freeze legacy `trader` users.
- Delete the public market code once flags have been off for a full cycle.
- Final `brands` → `instruments` rename once nothing references `brands`.
- Remove the `qeema` legacy key.
- Run a restore drill.
- **Exit criteria:** restore drill RTO is within target; zero references to `brands` remain.

## 4. Page-by-page matrix

| Route / file | Action | Phase |
|---|---|---|
| src/routes/__root.tsx | modify (noindex meta, institution context provider) | 1, 2 |
| src/routes/index.tsx | replace (institution portal) | 1 (strip pricing), 6 |
| market.tsx | remove → /offerings | 1 (flag), 11 delete |
| market_.$slug.tsx | gate → offerings.$id | 1, 7 |
| company.$id.tsx | gate (members-only unit profile) | 1, 2 |
| trade.$symbol.tsx | remove → transfer-window page | 1 (flag), 9 |
| shariah.tsx | gate (optional stream, within disclosure) | 1, 5 |
| legal.terms/privacy/risk/cookies/shariah-disclosures | replace (versioned, DB-backed) | 6 |
| request-access.tsx | modify (SSO, no anon directory) | 1, 3 |
| join.$slug.tsx | gate / institution-scoped | 1, 3 |
| invite.$token.tsx | modify (institution and domain) | 3 |
| auth.tsx | modify (remove sign-up and Google; then SSO) | 1, 3 |
| auth_.update-password.tsx | keep | — |
| docs.a11y / docs.states | gate (admin only) | 1 |
| unsubscribe.tsx | keep | — |
| robots[.]txt / sitemap[.]xml | modify | 1 |
| src/routes/email/* | modify (bilingual, tenant sender) | 2, 8 |
| src/routes/lovable | inventory and keep | 1 |
| api/instrument-assistant.ts | flag-off / published-only stopgap, then modify | 1, 10 |
| api/public/cron-alerts.ts | gate → lifecycle jobs | 8 |
| api/public/health (new) | new | 0 |
| _authenticated/route.tsx | modify (+ area layouts) | 2, 3 |
| workspace.tsx | modify | 5, 7 |
| company.settings.tsx | split, then modify | 0, 2, 3, 4 |
| company.audit.tsx | modify | 4 |
| company.submit.tsx | modify | 5, 6 |
| company.submissions.tsx | modify | 5 |
| invitations.tsx | keep (domain restriction) | 3 |
| access-requests.tsx | split, then modify | 0, 3 |
| admin.companies.tsx | modify (unit registry) | 2 |
| admin.investors.tsx | split, then modify | 0, 3, 4 |
| admin.submissions.tsx | replace (DD workbench) | 5 |
| shariah.review.tsx | modify (stream) | 5 |
| admin.email-log.tsx | keep (+ templates) | 8 |
| admin.health.tsx | keep (+ checks) | 4, 7 |
| admin.ops / admin.ops_.$id | modify (retarget smoke) | 7 |
| portfolio.tsx | modify (holdings & entitlements) | 7, 8 |
| portfolio_.realized.tsx | modify | 8 |
| settings.notifications.tsx | keep / modify | 8 |
| components: app-shell, mode-switcher | modify | 3 |
| brand-dashboard, platform-dashboard | replace | 5, 7 |
| instrument-assistant.tsx | modify | 10 |
| market-panels, candlestick, market-data | gate | 1, 9 |
| ui/calendar, ui/chart | modify (locale, RTL, Hijri) | 0 |
| src/components/submission-documents.tsx | modify (signed upload, sha256) | 0, 5 |
| src/components/legal-page.tsx | replace | 6 |
| src/components/motion-reveal.tsx | keep | — |
| src/lib/submissions/lifecycle.tsx | modify | 5 |
| src/lib/admin/listing.functions.ts | replace (approve_offering/open_subscription) | 7 |
| src/lib/trading/* (`place-order`, `order-mutations`, `book`, `cash`) | gate/freeze | 1, 4, 9 |
| src/lib/i18n*, src/lib/format.ts | modify | 0, 6 |
| drizzle/ | remove | 0 |
| New: _admin / _committee / _issuer / _participant layouts | new | 3 |
| New: institution settings | new | 2 |
| New: maker-checker inbox, institution audit | new | 4 |
| New: DD board, valuation, committee workspace, RFI | new | 5 |
| New: disclosure viewer | new | 6 |
| New: /offerings, offerings.$id, window admin, allocation console, cap table, eligibility/KYC admin | new | 3, 7 |
| New: distributions, NAV, statements, votes, inbox | new | 8 |
| New: transfer window / ROFR | new | 9 |

## 5. Cross-cutting concerns

**Security**
- Server/DB checks are authoritative; layouts exist for UX only.
- SSO plus aal2 MFA, with step-up on approvals, allocation and issuance; no consumer OAuth providers.
- Fail-closed per-user rate limits on subscribe, download, KYC upload, join and invite (Phase 3).
- KYC documents in a private bucket with signed URLs and access logs.
- Verify CSP, HSTS and frame-ancestors.
- Rotate CRON and service secrets; keep secrets out of `.env`.
- Pen-test before the first real offering.

**Audit**
- One hash-chain pattern, used by audit_log, submission_events, cap_table_events, escrow_ledger, disclosures and assistant_interactions.
- Immutability trigger on each; daily head-hash anchor; `integrity_report` verifies nightly via `ops_run_log` with alerts.
- Ops scripts never bypass immutability except via the migration-role-only GUC.

**i18n**
- Counsel-approved glossary that mirrors the namespaces.
- No "trading/market/listing" wording outside an enabled transfer window.
- Prevailing-language rule; optional Hijri companion dates; Latin digits.
- Money in minor units with currency; amounts in Arabic words for certificates.
- Limited per-institution terminology overrides (Phase 6), never on legal keys.
- Missing keys throw in dev and are reported in prod.

**a11y**
- Patterns for the wizard (focus, error summary), allocation result (polite live region, no animation), committee voting and the cap-table grid (aria-sort, caption).
- `MotionReveal` for entrances only; never animate figures.
- RTL and LTR axe runs on every new route via pages.py.

**Testing pyramid**
- Vitest units: formatters, schema, allocation math, SSE.
- SQL suites in security.sh/extra: tenant isolation generated from pg_policies, maker-checker, audit chain, state machines, supply/escrow invariants, allocation properties, concurrency.
- Playwright journeys: two-institution, proposal → issuance, refund, ROFR.
- Load tests: close and allocation.
- AI golden and red-team sets.

**Observability**
- Structured logs with request id; error tracker; uptime check on /health.
- Alerts on integrity failures, cron failures and auth anomalies.
- AI cost dashboard.

**Release process**
- PR → green CI (blocking) → merge the migration file only → apply in Lovable in order → regenerate types → merge the dependent code behind a flag → enable per institution.
- Grant revocations ship only after their authenticated replacements and fixture updates (see Phase 1 release order).
- Any AGENTS.md invariant change updates AGENTS.md and docs/interface-development-audit.ar.md in the same PR.
- Rollback note and backup per migration; never rewrite history.
- Keep the connected branch in a working state at all times.

**Go-live gates (MVP)**
- Anonymous probe 0 rows; two-institution isolation green; audit chain intact; maker-checker enforced; integrity invariants green; counsel sign-off; pen-test passed; restore procedure documented; assistant cannot reach undisclosed documents.

## 6. Per-phase team & gates

| Role | Responsibility / gate |
|---|---|
| Analyst | Turns owner decisions into specs and acceptance criteria. **Gate:** the phase cannot start without signed decisions for that phase. |
| Technical (DB architect) | Migrations, RPCs, RLS, the expand/backfill/contract order. **Gate:** `run.sh` green and a migration review checklist (search_path, grants, idempotency, audit in transaction). |
| Code | Server functions and UI. **Gate:** types regenerated, no `any`/Untyped casts, lint blocking. |
| UX | Flows, AR/EN copy, RTL, glossary. **Gate:** a11y suite plus RTL review and glossary conformance. |
| QA/Security | Test matrices, red team, load tests, pen-test. **Gate:** negative tests for every new table and RPC, plus the anon probe. |
| Legal-governance (in the analyst seat) | Counsel liaison. **Gate:** disclosure, terms and committee rules signed off (Phases 5, 6, 7, 9). |
| Integrator | Sequencing, Lovable apply log, flags. **Gate:** the migration ledger matches the repo before code is merged. |
| Verifier | Independent re-check of claims and exit criteria. **Gate:** sign-off that the phase Definition of Done (exit criteria) is met. |

| Phase | Expert agents involved |
|---|---|
| 0 | Technical, code, QA, integrator, verifier |
| 1 | QA/security (lead), code, integrator, verifier |
| 2 | Technical (lead), QA, legal (DSR), integrator, verifier |
| 3 | Technical, code, UX, QA, legal |
| 4 | Technical, QA (lead), legal, integrator |
| 5 | Every role |
| 6 | Legal (lead), UX, code |
| 7 | Every role, plus load testing |
| 8 | Technical, code, UX, legal |
| 9 | Every role |
| 10 | Code, QA red-team, legal |
| 11 | Integrator (lead), verifier |

## 7. Risks & mitigations

| Risk | Mitigation |
|---|---|
| Migration applied out of order or not applied (manual Lovable step) | Migration ledger and drift check; code flags; integrator gate |
| Revoking anon breaks public pages and e2e fixtures | Phase 1 release order: flag and authenticated replacements → fixtures → revoke |
| Assistant leaks undisclosed documents before Phase 10 | Phase 1 stopgap flag / published-only filter |
| Live `match_order` diverges from the repo (5 redefinitions) | Function-hash check in `integrity_report` |
| Tenant backfill breaks RLS for live users | Nullable column → backfill → NOT NULL across separate migrations; two-institution tests before the contract step |
| RESTRICT FKs block PDPL erasure | `dsr_erase_user` pseudonymization ships with or before `fin_fk_restrict` |
| Immutability triggers break reset/launch scripts | Retire or GUC-gate scripts in Phase 4 before triggers land |
| Simulated holdings become legal holdings | Archive to `legacy_positions`; backfill only after decision 13 |
| Renaming `brands` breaks types and code | View first; rename last (Phase 11) |
| `ADD VALUE` enum inside a transaction | Separate migration files |
| 16 KB offering_details cap | Disclosure content moves to its own tables |
| Regulatory misrepresentation (public "trading" wording) | Phase 1 lockdown; copy rewrite; counsel review |
| Allocation disputes | Deterministic, hashed, replayable runs; preview equals final; maker-checker |
| Real-money liability | Ledger-only escrow in MVP, labelled non-monetary; bank integration only after a legal opinion |
| Confidential PDFs sent to an external model | Only published disclosures; per-tenant switch; DPA |
| Lovable concurrent edits to large files | Split admin.investors (1,083 lines), company.settings and access-requests in Phase 0 |
| Stale line references | Re-verify at Phase 0 kickoff |
| Leavers who still hold units | Leaver policy decision; freeze as holder, remove as reviewer |
| Scope and timeline creep | MVP cut at Phase 7 (≈ 8–9 months); Phases 8–9 come after launch; full scope 12–14 months |

## 8. Owner decisions needed (deduplicated)

1. Single institution per deployment, or multi-institution SaaS? This decides whether `institution_id` is everywhere or only in config. The roadmap assumes it is everywhere.
2. Identity: institution SSO (SAML or OIDC, and which IdP) with a domain allowlist, or invite-only password login? Do external committee members get accounts?
3. Eligible participant categories (staff, faculty, students, alumni, funds), caps per category (absolute SAR, % of offering, % of salary), and the KYC verifier (HR, internal, or a provider).
4. Due diligence streams: which are mandatory? Is Shariah per institution, per offering or sukuk-only? Internal or external board? Should rulings be visible to the whole institution or only to eligible investors?
5. Committee composition, quorum, threshold, chair casting vote, recusal rules.
6. Maker-checker scope: which actions need two persons, and who are the checkers?
7. Valuer: internal finance or independent? Is the valuation binding on the price? What is the NAV/valuation policy per instrument type?
8. Required disclosure contents, governing law and forum, the counsel who signs off, the prevailing language, and whether Hijri dates are shown as primary or secondary.
9. Money: ledger-only escrow, payroll deduction, or bank or treasury integration? Distributions paid as real money or recorded only?
10. Min raise: all-or-nothing or a floor? Allocation method: pro-rata, priority tiers, or first-come?
11. Share classes and voting rights in v1? Lockups per class or per lot? Fractional fund units?
12. Secondary market: are transfer windows needed at launch? Frequency, pricing (fixed, NAV, call auction or bilateral), ROFR beneficiaries, order and exercise period?
13. Fate of the continuous order book and simulated cash and positions: delete, archive to `legacy_positions` (default), or keep behind a demo flag? May any simulated holding seed the cap table? What happens to legacy `trader` users at cutover?
14. Can unit members invest in their own unit's offering? Can a person hold several unit roles?
15. Retention of KYC documents, audit, statements and AI records; data residency (Supabase region, AI provider); audit anchoring target; erasure-by-pseudonymization acceptable under PDPL?
16. Platform operator access to institution data: break-glass with audit, or none.
17. Should the AI assistant exist during the subscription window? Disable entirely or limit to published documents until Phase 10? May it read confidential PDFs? Should committee and issuer helpers be built? Store full Q&A text or hashes? Who sets the budget and model?
18. Product name, rebrand and white-label approach; does anything stay public beyond landing and legal?
19. Keep `brand` as an asset class?
20. Statement cadence, Zakat and purification reporting, and whether email-only notification channels are enough.

Key source anchors:
- /home/user/value-trade/supabase/migrations/20261008030000_offerings_all_classes_and_security_review.sql (latest guard and publish definitions; the public RPC approvals)
- /home/user/value-trade/supabase/migrations/20260926101600_fixer_market_rules.sql (live `match_order`)
- /home/user/value-trade/supabase/migrations/20260924100400_governance_lockdown.sql (audit append-only by policy)
- /home/user/value-trade/supabase/migrations/20260708090828_*.sql (line 72: anon grant on `shariah_decisions`)
- /home/user/value-trade/src/routes/_authenticated/route.tsx
- /home/user/value-trade/src/routes/_authenticated/admin.investors.tsx (1,083 lines)
- /home/user/value-trade/src/lib/assistant/instrument-assistant.server.ts
- /home/user/value-trade/supabase/tests/security.sh
- /home/user/value-trade/supabase/ops/go_live_reset.sql
- /home/user/value-trade/AGENTS.md and /home/user/value-trade/docs/interface-development-audit.ar.md
