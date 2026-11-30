import { describe, expect, it } from "vitest";
import { isMissingRpcError, isMissingSchemaError } from "./missing-rpc";

describe("isMissingRpcError", () => {
  it("matches missing-function codes", () => {
    expect(isMissingRpcError({ code: "PGRST202" })).toBe(true);
    expect(isMissingRpcError({ code: "42883" })).toBe(true);
  });
  it("rejects other errors and non-objects", () => {
    expect(isMissingRpcError({ code: "42P01" })).toBe(false);
    expect(isMissingRpcError({ code: "42501" })).toBe(false);
    expect(isMissingRpcError(null)).toBe(false);
    expect(isMissingRpcError("PGRST202")).toBe(false);
    expect(isMissingRpcError({ code: 202 })).toBe(false);
  });
});

describe("isMissingSchemaError", () => {
  it("matches missing function, table and column codes", () => {
    for (const code of ["PGRST202", "PGRST204", "PGRST205", "42883", "42P01", "42703"]) {
      expect(isMissingSchemaError({ code })).toBe(true);
    }
  });
  it("rejects permission and unknown errors", () => {
    expect(isMissingSchemaError({ code: "42501" })).toBe(false);
    expect(isMissingSchemaError(undefined)).toBe(false);
  });
});
