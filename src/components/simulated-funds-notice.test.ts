import { describe, expect, it } from "vitest";
import { ar } from "@/lib/i18n/ar";
import en from "@/lib/i18n/en";

describe("simulated funds notice copy", () => {
  it("has non-empty static AR/EN copy", () => {
    for (const k of ["sim_fundsLabel", "sim_fundsBody"] as const) {
      expect(ar[k].length).toBeGreaterThan(0);
      expect(en[k].length).toBeGreaterThan(0);
    }
    expect(ar.sim_fundsLabel).toBe("أموال تجريبية");
    expect(en.sim_fundsLabel).toBe("Simulated funds");
  });
});
