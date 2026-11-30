import { describe, expect, it, vi } from "vitest";

vi.mock("@/integrations/supabase/client", () => ({ supabase: {} }));

import { gatesFromRows } from "./use-shariah-gates";
import { shariahDisplayStatus } from "@/lib/shariah/settings";

describe("gatesFromRows", () => {
  it("maps symbols (upper-cased) to known gate results and drops the rest", () => {
    const m = gatesFromRows([
      { symbol: "abc", shariah_gate: "not_applicable" },
      { symbol: "DEF", shariah_gate: "compliant" },
      { symbol: "GHI", shariah_gate: "bogus" },
      { symbol: 1, shariah_gate: "compliant" },
      null,
    ]);
    expect([...m.entries()]).toEqual([
      ["ABC", "not_applicable"],
      ["DEF", "compliant"],
    ]);
  });
  it("returns an empty map for a non-array (pending database update)", () => {
    expect(gatesFromRows(null).size).toBe(0);
  });
  it("a not-screened instrument never reads as non-compliant", () => {
    const gate = gatesFromRows([{ symbol: "X", shariah_gate: "not_applicable" }]).get("X");
    expect(shariahDisplayStatus(gate, "non_halal")).toBe("not_screened");
    expect(shariahDisplayStatus(undefined, "non_halal")).toBe("non_halal");
  });
});
