<!-- LOVABLE:BEGIN -->
> [!IMPORTANT]
> This project is connected to [Lovable](https://lovable.dev). Avoid rewriting
> published git history — force pushing, or rebasing/amending/squashing commits
> that are already pushed — as it rewrites history on Lovable's side and the
> user will likely lose their project history.
>
> Commits you push to the connected branch sync back to Lovable and show up in
> the editor, so keep the branch in a working state.
<!-- LOVABLE:END -->

## Interface motion
- Use the opt-in `MotionReveal` presentation wrapper for one-time viewport entrances and scoped institutional CSS for interactions; honor reduced motion and never animate live financial figures — why: accessible motion must not disrupt data inspection or colleagues' application logic.
- Keep the frontend content glossary, page inventory, and verification boundaries in `docs/interface-development-audit.ar.md`; distinguish generic instrument copy from class-specific brand management copy — why: concurrent frontend changes must preserve business meanings and avoid unsupported readiness claims.

## Database migrations
- A file in `supabase/migrations/` only takes effect once applied to the live database through Lovable's migration tool, byte-for-byte and in filename order — why: Git-pushed migrations are not auto-applied, and code calling unapplied functions breaks (see docs/database-migrations.md).
- Asset classes come only from `src/lib/market/asset-classes.ts`, mirrored by DB CHECK constraints on `brands`/`product_submissions` — why: UI, filters and the database must agree on one approved list.
- The investor assistant (`/api/instrument-assistant`) answers only from platform data built server-side in `src/lib/assistant/*.server.ts`, signed-in users, per-user daily rate limit — why: grounded answers, controlled cost.
- Class-specific prospectus fields live in `src/lib/submissions/offering-schema.ts` and are stored in `product_submissions.offering_details` — why: one definition drives the form, server validation and review.
- The investor assistant attaches up to 3 offering PDFs (≤8 MB each) as `input_file` to the model, only from published instruments whose source submission is `listed` (filter in `src/lib/assistant/offering-documents.ts`); `ENABLE_INSTRUMENT_ASSISTANT` in `src/lib/config/feature-flags.ts` (default on) disables the endpoint with 503 — why: real document summaries without a separate parsing service, never leaking undisclosed submissions.

## Roles & eligibility (Phase 3, partial)
- Institution role → action permissions live in `role_permissions` (DB) and `src/lib/tenants/permissions.ts` (TS), kept in parity by tests; server code checks `can(action, institution)` and admin RPCs re-check `_actor_can` — why: one permission matrix for UI and database.
- Eligibility settings (categories, caps, KYC verifier) are per-institution, versioned insert-only `eligibility_rules` rows with placeholder defaults from `src/lib/eligibility/settings.ts`; never hard-code owner decision 3, the lowest cap wins, a missing profile means pending, and eligibility is read-only until Phase 8 — why: the owner has not decided (see docs/internal-ipo/phase-3-eligibility-settings.md).
- KYC/compliance data never reaches the investor assistant (`src/lib/assistant/*` must not import eligibility or compliance modules); KYC documents only ever go in private storage — why: PII.
