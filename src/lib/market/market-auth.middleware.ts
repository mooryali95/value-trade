import { createMiddleware } from "@tanstack/react-start";

/**
 * Private lockdown (roadmap-v2 Phase 1): server-function middleware for
 * market reads. Like requireSupabaseAuth it puts a client that runs as the
 * signed-in caller (role `authenticated`) on `context.supabase`, but a
 * missing or invalid session fails with the stable code AUTH_REQUIRED, which
 * the UI turns into a sign-in prompt instead of an error.
 */
export const requireMarketAuth = createMiddleware({ type: "function" }).server(async ({ next }) => {
  const { getMarketClient } = await import("./market-client.server");
  const supabase = await getMarketClient();
  return next({ context: { supabase } });
});
