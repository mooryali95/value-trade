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

## 3. Private mode (optional, default OFF)

- What: `VITE_PRIVATE_MODE` (see `src/lib/config/private-mode.ts`). When set to
  `true` (also `1`/`on`/`yes`) at build time:
  - anonymous visitors on `/market`, `/market/$slug`, `/trade/$symbol`,
    `/company/$id` and `/shariah` are redirected to `/auth?redirect=…`
    (after hydration, once the browser session is known);
  - the Market/Shariah links are hidden from anonymous visitors (header,
    mobile menu, footer);
  - `/sitemap.xml` lists only `/` and the `/legal/*` pages (no instruments);
  - every page gets `<meta name="robots" content="noindex, nofollow">` and an
    `X-Robots-Tag: noindex, nofollow` response header.
- Where: Lovable project environment / build variables -> add
  `VITE_PRIVATE_MODE=true`, then republish (a `VITE_` value is baked into the
  build, so a rebuild is required to switch it on or off).
- Keep it OFF in CI/e2e: the e2e and a11y suites browse the market anonymously.
- Limitation: this is UI gating. Public market reads (`brands`,
  `public_*` RPCs) remain anon-readable at the database until their
  authenticated replacements ship (roadmap-v2 Phase 1, needs a migration).
- Verify: in a private window `/market` lands on `/auth`; `curl -I /` shows
  `X-Robots-Tag`; `/sitemap.xml` has no `/market` entries.
