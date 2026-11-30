# Pilot owner actions (invite-only access)

Actions only the project owner can take in the Lovable Cloud / Supabase
dashboard. Code cannot apply them; until they are done, the UI gating below
is cosmetic and a determined user could still create an account through the
Auth API directly.

## 1. Disable open signups in Supabase Auth

- Where: Lovable Cloud -> Auth settings (Supabase Dashboard -> Authentication -> Sign In / Providers -> "Allow new users to sign up").
- Set: **off**.
- Why: `/auth` no longer offers self-signup (`ENABLE_LEGACY_SELF_SIGNUP = false`
  in `src/lib/config/feature-flags.ts`). New accounts must only come from the
  server-side invitation / approval flow (`/request-access` -> admin approval ->
  invite e-mail -> `/auth/update-password`). Admin-issued invites keep working
  with signups disabled.
- Verify: an anonymous `supabase.auth.signUp(...)` call returns a
  "Signups not allowed" error; an approved invite still lands on
  `/auth/update-password`.

## 2. Disable the Google provider

- Where: Lovable Cloud -> Auth settings -> Providers -> Google (Supabase Dashboard -> Authentication -> Providers -> Google).
- Set: **disabled**.
- Why: the "Continue with Google" button is hidden by
  `ENABLE_GOOGLE_SIGN_IN = false`, but an enabled provider would still let any
  Google account create a profile via a crafted OAuth URL.
- Verify: `/auth` shows only e-mail/password sign-in plus the
  "Request access" link; starting a Google OAuth flow manually fails.

## Re-enabling (not recommended during the pilot)

Flip the matching flag in `src/lib/config/feature-flags.ts` **and** the
dashboard setting together, and update `src/lib/config/feature-flags.test.ts`
which pins both defaults to `false`.

## Unchanged

- E-mail/password sign-in for existing users (used by e2e tests).
- Password reset (`/auth?mode=forgot`).

## 3. Private mode (always on)

- `isPrivateMode()` now always returns true; `VITE_PRIVATE_MODE` is no longer
  needed. Anonymous visitors see only the landing page, legal pages, sign-in,
  password reset, request-access and invite flows. Market pages redirect to
  `/auth`, the sitemap lists only `/` and `/legal/*`, and every page is noindex.
- e2e and a11y suites browse market pages as a signed-in user.

## 4. Apply the Phase 1 lockdown migration

- Follow `docs/internal-ipo/phase-1-lockdown-owner-steps.md` (AR/EN): merge the
  code first, then apply `20261015090000_private_lockdown_anon.sql`
  byte-for-byte, run the verify SQL, check `STORAGE_*` / `DEFAULT_PRIVS_SKIPPED`
  warnings, and smoke-test with a signed-in hard refresh.
- Until it is applied, the database still lets anon read `brands` and the
  `public_*` RPCs even though the UI no longer does.
