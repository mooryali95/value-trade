import { describe, expect, it } from "vitest";
import { slugify } from "./slugify";

describe("slugify", () => {
  it("lowercases and joins words with dashes", () => {
    expect(slugify("  Acme Trading Co. ")).toBe("acme-trading-co");
  });
  it("falls back to 'company' when nothing usable remains", () => {
    expect(slugify("شركة")).toBe("company");
    expect(slugify("")).toBe("company");
  });
  it("caps the length at 40 characters", () => {
    expect(slugify("a".repeat(60))).toHaveLength(40);
  });
});
