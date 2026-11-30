import { describe, expect, it } from "vitest";
import { isMissingDbObject } from "./missing-object";

describe("isMissingDbObject", () => {
  it("recognises PostgREST and PostgreSQL missing-object codes", () => {
    for (const code of ["PGRST202", "PGRST205", "PGRST204", "42883", "42P01", "42703"]) {
      expect(isMissingDbObject({ code, message: "x" })).toBe(true);
    }
  });
  it("does not treat other errors as a pending database update", () => {
    expect(isMissingDbObject({ code: "42501" })).toBe(false);
    expect(isMissingDbObject({ code: "P0001", message: "FORBIDDEN" })).toBe(false);
    expect(isMissingDbObject(null)).toBe(false);
    expect(isMissingDbObject("PGRST202")).toBe(false);
    expect(isMissingDbObject({})).toBe(false);
  });
});
