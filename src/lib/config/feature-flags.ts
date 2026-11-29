/**
 * Feature flags — plain constants, not a remote-config system. This project
 * has no flag infrastructure; wiring one for a single boolean would be
 * over-engineering. When a flag needs runtime/per-user toggling later,
 * promote it into a real system then.
 */

/**
 * Controls whether the legacy direct self-signup form (email + password,
 * instant account, no approval) is still reachable from /auth.
 *
 * Open signup is replaced by the gated access-request flow
 * (/request-access). Accounts are created from e-mail links the server
 * sends after an approval or for a company invitation (Supabase Auth
 * invitation -> /auth/update-password), or by Google sign-in. If direct
 * signup ever needs to come back temporarily, flip this back to `true` --
 * no other code changes needed. Note that the Supabase Auth setting
 * "allow new users to sign up" is separate (Lovable Cloud auth settings).
 */
export const ENABLE_LEGACY_SELF_SIGNUP = false;

/**
 * Controls whether the "Continue with Google" button is shown on /auth.
 *
 * Invite-only pilot: Google OAuth would let any Google account create a
 * profile without going through /request-access, so it is OFF by default,
 * consistent with ENABLE_LEGACY_SELF_SIGNUP. Hiding the button is only the
 * UI half; the owner must also disable the Google provider and new-user
 * signups in the Supabase Auth settings (docs/internal-ipo/pilot-owner-actions.md).
 */
export const ENABLE_GOOGLE_SIGN_IN = false;

/**
 * Kill switch for the investor assistant endpoint (/api/instrument-assistant).
 * ON by default (current behaviour). Set to `false` to make the endpoint
 * return 503 ASSISTANT_DISABLED without calling the AI gateway.
 */
export const ENABLE_INSTRUMENT_ASSISTANT = true;

/**
 * Temporary four-eyes guard on the Shariah review of product submissions
 * (reviewSubmission): the reviewer may not be the submitter nor a member of
 * the submitting company (REVIEW_FOUR_EYES_VIOLATION). Server-side only, it
 * touches no anonymous flow; set to `false` to fall back to the database
 * function's own checks. Remove once review_submission enforces it in SQL.
 */
export const ENFORCE_REVIEW_FOUR_EYES = true;
