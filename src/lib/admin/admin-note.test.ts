import { describe, expect, it } from "vitest";
import { ADMIN_NOTE_MIN_LENGTH, isValidAdminNote, parseRequiredAdminNote } from "./admin-note";
import { parseAdjustInput } from "@/lib/trading/cash-input";

const USER = "11111111-1111-4111-8111-111111111111";

describe("parseRequiredAdminNote", () => {
  it("requires a trimmed note of the minimum length", () => {
    expect(() => parseRequiredAdminNote(undefined)).toThrow(/^ADMIN_NOTE_REQUIRED$/);
    expect(() => parseRequiredAdminNote(null)).toThrow(/^ADMIN_NOTE_REQUIRED$/);
    expect(() => parseRequiredAdminNote("")).toThrow(/^ADMIN_NOTE_REQUIRED$/);
    expect(() => parseRequiredAdminNote("   ok   ")).toThrow(/^ADMIN_NOTE_REQUIRED$/);
    expect(parseRequiredAdminNote("  Wire ref 42  ")).toBe("Wire ref 42");
    expect(parseRequiredAdminNote("x".repeat(ADMIN_NOTE_MIN_LENGTH))).toHaveLength(ADMIN_NOTE_MIN_LENGTH);
  });

  it("rejects wrong types and overlong notes", () => {
    expect(() => parseRequiredAdminNote(42)).toThrow(/^INVALID_INPUT$/);
    expect(() => parseRequiredAdminNote("x".repeat(281))).toThrow(/^INVALID_INPUT$/);
  });

  it("client mirror agrees", () => {
    expect(isValidAdminNote(" abc ")).toBe(false);
    expect(isValidAdminNote("Allocation per board memo")).toBe(true);
    expect(isValidAdminNote("x".repeat(281))).toBe(false);
  });
});

describe("admin inputs require a note", () => {
  it("cash adjustments", () => {
    expect(() => parseAdjustInput({ userId: USER, kind: "deposit", amount: 10 })).toThrow(/^ADMIN_NOTE_REQUIRED$/);
    expect(() => parseAdjustInput({ userId: USER, kind: "deposit", amount: 10, note: "ok" })).toThrow(/^ADMIN_NOTE_REQUIRED$/);
    expect(() => parseAdjustInput({ userId: USER, kind: "deposit", amount: 10.001, note: "Wire ref 42" })).toThrow(/^INVALID_AMOUNT$/);
    expect(parseAdjustInput({ userId: USER, kind: "withdrawal", amount: 10, note: "  Wire ref 42 " })).toEqual({
      userId: USER, kind: "withdrawal", amount: 10, note: "Wire ref 42",
    });
  });
});
