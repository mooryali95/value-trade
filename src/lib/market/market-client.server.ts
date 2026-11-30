/**
 * Market-data client for server functions (Phase 1, private lockdown).
 *
 * The platform is internal-only: market data (brands, public_* RPCs, the
 * order book) is readable by signed-in users only. Reads therefore run as
 * the caller, with their own access token (role `authenticated`), never as
 * anon and never with the service role. This works both before and after
 * 20261015090000_private_lockdown_anon.sql is applied, because
 * `authenticated` holds EXECUTE on every market function in both states.
 *
 * Without a valid bearer token (an anonymous visitor, or a server render
 * that has no browser session) this throws the stable code AUTH_REQUIRED,
 * which the UI turns into a sign-in prompt instead of an error.
 */
import { createClient, type SupabaseClient } from "@supabase/supabase-js";
import type { Database } from "@/integrations/supabase/types";

export type MarketClient = SupabaseClient<Database>;

export const AUTH_REQUIRED = "AUTH_REQUIRED";

/** The bearer token of the current request, or null when there is none. */
async function requestToken(): Promise<string | null> {
  try {
    const { getRequest } = await import("@tanstack/react-start/server");
    const header = getRequest()?.headers?.get("authorization") ?? "";
    if (!header.startsWith("Bearer ")) return null;
    const token = header.slice("Bearer ".length).trim();
    return token.split(".").length === 3 ? token : null;
  } catch {
    return null;
  }
}

/** A client that runs as the signed-in caller. Throws AUTH_REQUIRED otherwise. */
export async function getMarketClient(): Promise<MarketClient> {
  const url = process.env["SUPABASE_URL"];
  const key = process.env["SUPABASE_PUBLISHABLE_KEY"];
  if (!url || !key) {
    console.error("[market-client] Supabase env missing");
    throw new Error("MARKET_DATA_UNAVAILABLE");
  }
  const token = await requestToken();
  if (!token) throw new Error(AUTH_REQUIRED);
  const client = createClient<Database>(url, key, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: {
      headers: { Authorization: `Bearer ${token}` },
      fetch: (input, init) => {
        const h = new Headers(input instanceof Request ? input.headers : undefined);
        new Headers(init?.headers).forEach((v, k) => h.set(k, v));
        h.set("apikey", key);
        return fetch(input as never, { ...init, headers: h });
      },
    },
  });
  const { data, error } = await client.auth.getClaims(token);
  if (error || !data?.claims?.sub) throw new Error(AUTH_REQUIRED);
  return client;
}

/** PostgREST "permission denied" (42501): anon after the lockdown. */
export function isPermissionDenied(error: { code?: string } | null | undefined): boolean {
  return error?.code === "42501";
}
