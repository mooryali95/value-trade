import { createClient } from "@supabase/supabase-js";
import type { Database } from "@/integrations/supabase/types";

/**
 * Publishable-key client, kept ONLY for token verification (auth.getClaims
 * in src/routes/api/instrument-assistant.ts). Never use it for data reads:
 * after the private lockdown anon reads nothing. Opaque `sb_` keys are
 * not JWTs, so the bearer header is stripped and only `apikey` is sent.
 */
export function getPublicClient() {
  const url = process.env['SUPABASE_URL']!;
  const key = process.env['SUPABASE_PUBLISHABLE_KEY']!;
  return createClient<Database>(url, key, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: {
      fetch: (input, init) => {
        const h = new Headers(init?.headers);
        if (key.startsWith("sb_") && h.get("Authorization") === `Bearer ${key}`) {
          h.delete("Authorization");
        }
        h.set("apikey", key);
        return fetch(input as never, { ...init, headers: h });
      },
    },
  });
}
