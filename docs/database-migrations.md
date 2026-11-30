# Database migrations — team workflow

## Incident 2026-10-01: "Market data temporarily unavailable" (بيانات السوق غير متاحة مؤقتًا)

**Symptom.** `/` and `/market` showed the market error card. Server log:
`[public-market] overview failed PGRST202` (PostgREST: function not found).

**Root cause.** 32 migration files (`20260924100000_*` … `20260926101800_*`)
were committed to `supabase/migrations/` through Git, but **committing a SQL
file does not run it**. The live database stopped at `20260820131622`, so the
code called `public_market_overview` / `public_market_summary` which did not
exist yet.

**Fix.** Every pending file was applied to the database, in filename order,
byte-for-byte, through Lovable's migration tool (each one in its own
transaction), then the page was re-checked.

## Rules for everyone working on this repo

1. A new file in `supabase/migrations/` is **not** live until it is applied.
   After pushing one from Git, ask Lovable in chat: *"apply pending migration
   `<file name>`"*. Lovable must submit the file contents unchanged.
2. Never edit a migration that was already applied; add a new one instead.
3. Do not merge code that calls a new database function/table before its
   migration is applied — the app will break exactly like the incident above.
4. Check drift at any time:
   ```sql
   select version from supabase_migrations.schema_migrations order by version desc limit 5;
   ```
   and compare with `ls supabase/migrations | tail -5`. They must match.
5. Run `bash supabase/tests/run.sh` (needs PostgreSQL 16) before pushing
   migrations: it applies all files on a throwaway database and runs the
   security checks.
6. A `PGRST202` / "function not found" or "relation does not exist" error in
   the server log almost always means an unapplied migration — check rule 4
   first.

## Phase 1 private lockdown (`20261015090000_private_lockdown_anon.sql`)

- Order: the app code that reads market data as the signed-in user
  (`src/lib/market/market-client.server.ts`, used by
  `public-market.server.ts` and `getBook`) merges first; the owner then
  applies the migration byte-for-byte in Lovable. The code works in both
  states because `authenticated` holds EXECUTE on every market function
  before and after the migration; anonymous visitors get `AUTH_REQUIRED`
  (a sign-in prompt) in both states.
- After applying, verify: `SELECT has_function_privilege('anon','public.public_instrument(text)','EXECUTE');`
  returns `false`, and a signed-in member still sees `/market`.
- The migration ends with a self-check that raises `PRIVATE_LOCKDOWN_FAILED`
  if anon keeps any table, column, sequence, function (`prokind` f/p) or
  policy path in `public`. Covered in CI by `supabase/tests/extra/p_private_lockdown.sh`.

## Phase 2 institution tenancy and Shariah gate (`20261020090000`–`20261020090300`)

Apply byte-for-byte in Lovable, in this order:

1. `20261020090000_institutions_tenancy.sql`: `institutions` (default row
   `00000000-0000-0000-0000-000000000001`), `companies.institution_id`
   (NOT NULL, literal default, FK), `institution_members` (backfilled:
   platform_admin -> admin, company members -> member, kept in sync by
   triggers), helpers `is_institution_member(uuid)` / `is_institution_admin(uuid)`.
2. `20261020090100_institution_shariah_settings.sql`: `institution_shariah_settings`
   (default institution = `mandatory`), `brands.shariah_required` and
   `product_submissions.shariah_required` (NOT NULL DEFAULT true; client
   inserts are forced to true).
3. `20261020090200_shariah_gate.sql`: `shariah_gate`, `shariah_gate_symbol`,
   `shariah_buy_blocked`, `shariah_buy_blocked_symbol` (service_role only).
4. `20261020090300_shariah_gate_couplings.sql`: `set_instrument_published`,
   `approve_listing`, `match_order`, `shariah_decisions_enforce` re-created
   from their latest bodies with only the Shariah check routed through the gate.

- Behavior is identical while the default institution stays `mandatory` and
  `shariah_required = true`. The app calls no new RPC, so code merged before
  these are applied keeps working.
- Each file ends with a self-check (anon has nothing; authenticated has no
  EXECUTE on trigger/gate functions). Covered in CI by
  `supabase/tests/extra/q_institution_shariah_gate.sh`.

## Phase 2 slice 2 (`20261101090000`–`20261101090200`)

Apply **after** `20261020090300`, byte-for-byte, in this exact filename order:

1. `20261101090000_shariah_gate_readers.sql` — integrity_report / review_submission read the Shariah gate; new `public_shariah_gates()` (authenticated only).
2. `20261101090050_shariah_required_write_path.sql` — issuer `shariah_required` derived from the institution mode; `approve_listing` syncs it to the brand.
3. `20261101090100_institution_scoped_reads.sql` — brands/companies/orders/trades/positions RLS and the `public_*` market RPCs scoped to the caller's institution(s); platform_admin stays global.
4. `20261101090200_institution_admin_rpcs.sql` — audited institution admin RPCs (`admin_update_institution`, `admin_update_institution_shariah_settings`, `admin_update_institution_settings`, `get_my_institution_shariah_policy`; service_role only, `audit_log` row in the same transaction).

**Never re-run `20261020090100`** once any `product_submissions` or `brands` row has `shariah_required = false` (any optional-mode use): its self-check aborts. Roll forward only, with a new later-dated migration. A listed optional(false) submission sets `brands.shariah_required = false` via `approve_listing`, the gate returns `not_applicable`, and the UI shows "Not Shariah-screened" (never "non-compliant").

**Owner sign-off required before step 3.** `20261101090100` is a behaviour change: it backfills **every existing auth user** into the default institution (`00000000-0000-0000-0000-000000000001`) as `member`, and adds the signup trigger `trg_auth_user_default_institution` so every new user joins it. With the single default institution, reads are identical to today; once a second institution exists, its data is invisible to default-institution members. Do not apply it without that sign-off.

Live safety: the app works before these are applied. the institution panel (`/admin/ops?tab=institution`, and the settings section on `/workspace`) shows "Pending database update" (read-only) once a save hits the missing RPC, the submit wizard behaves as mandatory, Shariah pills fall back to the ruling in force (missing function `PGRST202` / column `PGRST204` are detected by `src/lib/db/missing-object.ts` and `src/lib/supabase/missing-rpc.ts`). Full owner steps and verification SQL: `docs/internal-ipo/phase-2-slice-2-owner-steps.md`.
