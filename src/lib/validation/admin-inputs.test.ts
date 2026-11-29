import { describe, expect, it } from "vitest";
import { EMAIL_RE, SYMBOL_RE, validateAmount } from "./admin-inputs";

describe("EMAIL_RE", () => {
  it("accepts a plain address and rejects malformed ones", () => {
    expect(EMAIL_RE.test("a@b.co")).toBe(true);
    expect(EMAIL_RE.test("a@b")).toBe(false);
    expect(EMAIL_RE.test("a b@c.d")).toBe(false);
    expect(EMAIL_RE.test("")).toBe(false);
  });
});

describe("validateAmount", () => {
  it("accepts positive amounts with up to 2 decimals within the cap", () => {
    expect(validateAmount("1")).toBe(true);
    expect(validateAmount(" 10.5 ")).toBe(true);
    expect(validateAmount("0.01")).toBe(true);
    expect(validateAmount("1000000000")).toBe(true);
  });
  it("rejects zero, negatives, extra decimals, over-cap and junk", () => {
    expect(validateAmount("0")).toBe(false);
    expect(validateAmount("-5")).toBe(false);
    expect(validateAmount("1.234")).toBe(false);
    expect(validateAmount("1000000000.01")).toBe(false);
    expect(validateAmount("1e3")).toBe(false);
    expect(validateAmount("")).toBe(false);
  });
});

describe("SYMBOL_RE", () => {
  it("accepts 1-32 safe characters only", () => {
    expect(SYMBOL_RE.test("VU.A-1_x")).toBe(true);
    expect(SYMBOL_RE.test("")).toBe(false);
    expect(SYMBOL_RE.test("a".repeat(33))).toBe(false);
    expect(SYMBOL_RE.test("AB CD")).toBe(false);
  });
});
