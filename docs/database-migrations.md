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
