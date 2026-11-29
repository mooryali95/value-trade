## Required fixes

Spot-checked: there are 58 migrations, `shariah_decisions` is granted to anon at 20260708090828:72, admin.investors.tsx is 1,083 lines, and `api/public` contains only `cron-alerts.ts`. Everything else, including the 1,444 keys and the line numbers, was not re-verified.

### A. Unsafe ordering and security

1. **Phase 1 deploy order.** Revoking anon breaks public pages that still call `public_*` RPCs and e2e tests that hit them. Add to Phase 1: "Release order: (1) ship the `private_mode` flag and the authenticated replacements for the `brands` read and the `public_*` reads, then turn the flag on; (2) update the e2e/a11y fixtures that browse anonymously; (3) only then apply `20261205_000_revoke_anon_market.sql`. Before dropping `brands_public_read_published`, confirm an authenticated SELECT policy exists, so signed-in users keep read access."
2. **The assistant leak stays live until Phase 10.** The blocker "service-role read sends every submission document, including undisclosed ones" is unsafe to leave open for about 9 months. Add to Phase 1: "Stopgap: the `/api/instrument-assistant` endpoint is disabled by an `ops_settings` flag, or limited to documents of published instruments only, until Phase 10. Update the AGENTS.md assistant rule in the same PR."
3. **Consumer Google OAuth is not addressed.** Add to Phase 1: "Disable the Google OAuth provider and public sign-up in Supabase Auth, and remove the sign-up and Google buttons from auth.tsx."
4. **RESTRICT FKs conflict with PDPL erasure.** Phase 2's `fin_fk_restrict` makes user deletion fail. Add: "Deleting a user becomes pseudonymization (profile PII scrubbed, auth user disabled) through a `dsr_erase_user` RPC. This must ship with or before `fin_fk_restrict`; Phase 6 DSR builds on it."
5. **Backfilling `audit_log` versus the hash chain.** Add to Phase 4: "The chain is seeded only after the Phase 2 `institution_id` backfill on `audit_log` has completed. Genesis `prev_hash` is computed per institution over existing rows, in `id` order, in the same migration that installs the immutability trigger."
6. **Immutability triggers break `go_live_reset.sql` and `launch_bundle`.** Add to Phase 4: "Before append-only triggers land on `cash_ledger`, `trades` and `unit_issuances`, either retire `supabase/ops/go_live_reset.sql` and `launch_bundle` or rewrite them to use a session-scoped bypass GUC that only the migration role can set. Do not wait for Phase 11."
7. **Phase 4 is not really parallel to Phase 3.** `execute_pending_action` needs the role/permission matrix and the eligibility tables. Change the Phase 4 dependencies to: "Phase 2; the `role_permissions` matrix from Phase 3 must be applied first; routing eligibility actions through maker-checker lands after Phase 3."
8. **Cap-table seed from simulated positions.** Phase 7's "projection backfill from positions and unit_issuances" would turn simulated holdings into legal holdings. Add: "Backfill only after owner decision 13 is signed. By default, simulated positions are archived to `legacy_positions` and are not carried into `cap_table_events`."
9. **Phase 1 dependency.** It says "none", but the security.sh probe relies on the Phase 0 ledger and drift check. Change to: "Depends on Phase 0's migration ledger. Phase 1 can start in parallel with Phase 0 but cannot exit before it."

### B. Gaps not placed in any phase

10. Add to Phase 2: "Email infrastructure is tenant-aware (per-institution sender and templates), with legal-notice delivery guarantees: logged and re-sendable." This places "Email infra not tenant-aware [medium]".
11. Add to Phase 8: "Bilingual AR/EN emails for every lifecycle template, with a parity test." This places "Bilingual emails [medium]".
12. Add to Phase 3: "Admin investor search: prefix and name search over `profiles`, server-paginated." This places "Admin investor lookup by exact e-mail only [medium]".
13. Add to Phase 1: "Inventory every `src/routes/api/**` route and every Supabase edge function, recorded in docs/interface-development-audit.ar.md." This places "Public API routes not inventoried [medium]".
14. Add to Phase 5: "Nav and route labels for Shariah come from the institution's enabled streams. Remove the hard-coded Shariah nav items." This places "Shariah wording is hard-wired in navigation [high]".
15. Add to Phase 3: "Per-user fail-closed rate limits extended to invite, join, KYC upload and download." The gap "Rate limits cover public writes and the assistant only" currently appears only in §5.
16. Add to Phase 6: "Per-institution terminology overrides table, which cannot override legal keys." This currently appears only in §5.
17. Add to Phase 0: "Missing-key handling: dev throws, prod logs to the error tracker." This places "Missing translations fail silently [medium]".
18. Add to Phase 7: "Holder documents: allocation notice, AR/EN unit certificate with the amount in Arabic words." This places "No holder-facing documents [medium]".
19. Add to Phase 8, or mark as accepted debt: "Realized P&L uses incremental or cached computation" and "replace polling with realtime". These place the low-severity gaps "Realized P&L recomputed" and "Polling UI".
20. Add to Phase 0: "Split admin.investors.tsx (1,083 lines), company.settings and access-requests into subcomponents before Phase 3 touches them." This is currently only in the risk table.

### C. Exit criteria and Definition of Done missing

21. Add exit criteria:
    - **Phase 4:** "Self-approval is refused in SQL; a tampered row is flagged by `integrity_report`; every privileged JS `writeAudit` call has been removed."
    - **Phase 5:** "Every transition is covered by pgTAP (allowed and refused); an institution with Shariah off can publish; recusal is excluded from quorum."
    - **Phase 8:** "Entitlements reconcile to the cap table at the record date; statements hash-verified."
    - **Phase 9:** "`match_order` is unreachable outside an open window; ROFR exercise is tested end to end."
    - **Phase 10:** "Red-team suite passes; no undisclosed document reaches the model (asserted by test)."
    - **Phase 11:** "Restore drill RTO is within target; zero references to `brands` remain."

### D. Matrix corrections

22. Add these rows:
    - `src/routes/__root.tsx` | modify (noindex meta, institution context provider) | 1, 2
    - `src/routes/email/*` | modify (bilingual, tenant sender) | 2, 8
    - `src/components/submission-documents.tsx` | modify (signed upload, sha256) | 0, 5
    - `src/components/legal-page.tsx` | replace | 6
    - `src/lib/submissions/lifecycle.tsx` | modify | 5
    - `src/lib/admin/listing.functions.ts` | replace (approve_offering/open_subscription) | 7
    - `src/lib/trading/*` (`place-order`, `order-mutations`, `book`, `cash`) | gate/freeze | 1, 4, 9
    - `src/components/motion-reveal.tsx` | keep | —
    - `src/lib/i18n*`, `src/lib/format.ts` | modify | 0, 6
    - `drizzle/` | remove | 0
22a. Fix the row "New: disclosure viewer, institution settings | 6 (settings in 2)". Split it into two rows: "institution settings | new | 2" and "disclosure viewer | new | 6".
22b. Add a row for the `src/routes/lovable` directory: "inventory and keep".

### E. Timeline and claims

23. The serial sum of the MVP phases (0–7) is about 32–40 weeks. Changing the size of Phase 7 is optional, but state it plainly: "MVP ≈ 8–9 months with Phases 3∥4 and 6 overlapped; full scope 12–14 months." The current "9–12 months" total for everything is optimistic.
24. Mark unverified figures: "1,444-key parity", "Shariah granted three times (…:72, …:72, …:446)" and the `toLocale*` line numbers. Add: "Line references to be re-verified at Phase 0 kickoff."
25. AGENTS.md rules change in Phases 0, 7 and 10 (asset classes reference table, offering fields moving to typed columns, assistant document sources). Add to §3 rules: "Any change to an AGENTS.md invariant updates AGENTS.md and docs/interface-development-audit.ar.md in the same PR."

## Verdict

**NEEDS-FIX.** The blockers are fixes 1, 2, 4, 6 and 8. All other blocker/high gaps are placed except the high-severity Shariah nav wording (fix 14) and consumer Google OAuth (fix 3), which is only partly covered.