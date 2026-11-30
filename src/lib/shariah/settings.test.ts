import { describe, expect, it } from "vitest";
import {
  MANDATORY_SHARIAH_SETTINGS,
  effectiveShariahRequired,
  leavingMandatory,
  settingsFromRow,
  shariahDisplayStatus,
  shariahReviewToggleVisible,
  shariahUiVisible,
  validateSettingsInput,
} from "./settings";

const base = {
  institutionId: "00000000-0000-0000-0000-000000000001",
  nameAr: "مؤسسة",
  nameEn: "Inst",
  mode: "optional" as const,
  defaultRequired: true,
  rescreenIntervalMonths: 12,
  tradingEffect: "block_buys" as const,
};

describe("shariah settings", () => {
  it("falls back to mandatory for missing or malformed rows", () => {
    expect(settingsFromRow(null)).toEqual(MANDATORY_SHARIAH_SETTINGS);
    expect(settingsFromRow({ mode: "weird", rescreen_interval_months: 0 })).toEqual(MANDATORY_SHARIAH_SETTINGS);
    expect(settingsFromRow({ mode: "optional", default_required: false, rescreen_interval_months: 6, trading_effect: "none" }))
      .toEqual({ mode: "optional", defaultRequired: false, rescreenIntervalMonths: 6, tradingEffect: "none" });
  });
  it("shows Shariah UI unless disabled and the toggle only when optional", () => {
    expect(shariahUiVisible("disabled")).toBe(false);
    expect(shariahUiVisible("optional")).toBe(true);
    expect(shariahUiVisible("mandatory")).toBe(true);
    expect(shariahReviewToggleVisible("optional")).toBe(true);
    expect(shariahReviewToggleVisible("mandatory")).toBe(false);
    expect(shariahReviewToggleVisible("disabled")).toBe(false);
  });
  it("mirrors the DB guard for shariah_required", () => {
    expect(effectiveShariahRequired("mandatory", false, false)).toBe(true);
    expect(effectiveShariahRequired("disabled", false, false)).toBe(true);
    expect(effectiveShariahRequired("optional", false, true)).toBe(false);
    expect(effectiveShariahRequired("optional", undefined, false)).toBe(false);
    expect(effectiveShariahRequired("optional", undefined, true)).toBe(true);
  });
  it("never shows 'not screened' as non-compliant", () => {
    expect(shariahDisplayStatus("not_applicable", "non_halal")).toBe("not_screened");
    expect(shariahDisplayStatus("not_applicable", null)).toBe("not_screened");
    expect(shariahDisplayStatus("non_compliant", null)).toBe("non_halal");
    expect(shariahDisplayStatus("compliant", null)).toBe("halal");
    expect(shariahDisplayStatus("required_missing", null)).toBe("none");
    expect(shariahDisplayStatus(undefined, "reviewing")).toBe("reviewing");
    expect(shariahDisplayStatus(null, null)).toBe("none");
  });
  it("validates settings input", () => {
    expect(validateSettingsInput(base)).toBeNull();
    expect(validateSettingsInput({ ...base, nameEn: " " })).toBe("INVALID_NAME");
    expect(validateSettingsInput({ ...base, rescreenIntervalMonths: 61 })).toBe("INVALID_INTERVAL");
    expect(validateSettingsInput({ ...base, mode: "x" as never })).toBe("INVALID_MODE");
    expect(validateSettingsInput({ ...base, tradingEffect: "x" as never })).toBe("INVALID_TRADING_EFFECT");
  });
});

describe("leavingMandatory", () => {
  it("is true only when moving out of mandatory", () => {
    expect(leavingMandatory("mandatory", "optional")).toBe(true);
    expect(leavingMandatory("mandatory", "disabled")).toBe(true);
    expect(leavingMandatory("mandatory", "mandatory")).toBe(false);
    expect(leavingMandatory("optional", "disabled")).toBe(false);
    expect(leavingMandatory("disabled", "mandatory")).toBe(false);
  });
});
