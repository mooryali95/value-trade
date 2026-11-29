import { describe, expect, it } from "vitest";
import { formatDay, formatDayTime, formatHijri, formatMoneyMinor } from ".";

const ARABIC_INDIC = /[٠-٩۰-۹]/;

describe("dates", () => {
  it("uses Latin digits in Arabic", () => {
    const iso = "2026-09-24T10:00:00Z";
    for (const s of [formatDay(iso, "ar"), formatDayTime(iso, "ar"), formatHijri(iso, "ar")]) {
      expect(s).not.toMatch(ARABIC_INDIC);
      expect(s).toMatch(/\d/);
    }
    expect(formatDay(iso, "ar", "long")).toContain("2026");
  });

  it("rolls the day at Riyadh midnight (UTC+3), not UTC", () => {
    expect(formatDay("2026-09-24T20:59:00Z", "en")).toMatch(/^24 Sep/);
    expect(formatDay("2026-09-24T21:00:00Z", "en")).toMatch(/^25 Sep/);
  });

  it("returns empty for missing or invalid input", () => {
    expect(formatDay(null, "ar")).toBe("");
    expect(formatDayTime("nope", "en")).toBe("");
    expect(formatHijri(undefined, "en")).toBe("");
  });
});

describe("formatMoneyMinor", () => {
  it("formats halalas exactly", () => {
    expect(formatMoneyMinor(123456789)).toBe("1,234,567.89");
    expect(formatMoneyMinor(5)).toBe("0.05");
    expect(formatMoneyMinor(0)).toBe("0.00");
    expect(formatMoneyMinor(-150)).toBe("-1.50");
    expect(formatMoneyMinor("100", { currency: "SAR" })).toBe("1.00 SAR");
  });

  it("stays exact beyond Number.MAX_SAFE_INTEGER", () => {
    expect(formatMoneyMinor(9007199254740993n)).toBe("90,071,992,547,409.93");
    expect(formatMoneyMinor("9007199254740993")).toBe("90,071,992,547,409.93");
  });

  it("rejects non-integer input", () => {
    expect(formatMoneyMinor(1.5)).toBe("—");
    expect(formatMoneyMinor("12a")).toBe("—");
    expect(formatMoneyMinor(Number.MAX_SAFE_INTEGER + 2)).toBe("—");
  });
});
