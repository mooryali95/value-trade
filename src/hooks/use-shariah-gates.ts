import { useQuery } from "@tanstack/react-query";
import { supabase } from "@/integrations/supabase/client";
import { isShariahGateResult, type ShariahGateResult } from "@/lib/shariah/gate";
import { isMissingDbObject } from "@/lib/db/missing-object";

export type ShariahGates = { bySymbol: Map<string, ShariahGateResult>; pendingDbUpdate: boolean };

const EMPTY: ShariahGates = { bySymbol: new Map(), pendingDbUpdate: false };

/** Pure: rows of public_shariah_gates() -> symbol map (unknown values dropped). */
export function gatesFromRows(rows: unknown): Map<string, ShariahGateResult> {
  const out = new Map<string, ShariahGateResult>();
  if (!Array.isArray(rows)) return out;
  for (const r of rows) {
    const sym = (r as { symbol?: unknown })?.symbol;
    const gate = (r as { shariah_gate?: unknown })?.shariah_gate;
    if (typeof sym === "string" && isShariahGateResult(gate)) out.set(sym.toUpperCase(), gate);
  }
  return out;
}

/**
 * The Shariah gate of each published instrument the caller can see
 * (public_shariah_gates, 20261101090000). Live safety: until that migration
 * is applied (PGRST202) or for a visitor (permission denied) this returns an
 * empty map and every pill keeps its legacy ruling-based label.
 */
export function useShariahGates(): ShariahGates {
  const q = useQuery({
    queryKey: ["shariah-gates"],
    staleTime: 60_000,
    retry: false,
    queryFn: async (): Promise<ShariahGates> => {
      const { data, error } = await (supabase as unknown as {
        rpc: (fn: string) => Promise<{ data: unknown; error: { code?: string } | null }>;
      }).rpc("public_shariah_gates");
      if (error) return { bySymbol: new Map(), pendingDbUpdate: isMissingDbObject(error) };
      return { bySymbol: gatesFromRows(data), pendingDbUpdate: false };
    },
  });
  return q.data ?? EMPTY;
}
