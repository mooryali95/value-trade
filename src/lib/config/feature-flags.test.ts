import { describe, expect, it } from "vitest";
import { ENABLE_GOOGLE_SIGN_IN, ENABLE_LEGACY_SELF_SIGNUP } from "./feature-flags";

// Invite-only pilot: every self-service account creation path on /auth must
// default to OFF. Flipping one on is a deliberate, reviewed change.
describe("invite-only auth flags", () => {
  it("keeps legacy self-signup off by default", () => {
    expect(ENABLE_LEGACY_SELF_SIGNUP).toBe(false);
  });
  it("keeps Google sign-in off by default", () => {
    expect(ENABLE_GOOGLE_SIGN_IN).toBe(false);
  });
});
