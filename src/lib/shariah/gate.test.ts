import { describe, expect, it } from "vitest";
import {
  SHARIAH_GATE_RESULTS,
  isShariahReady,
  requestShariahReviewValue,
  shariahDisplayStatus,
  showShariahUi,
} from "./gate";

describe("isShariahReady", () => {
  it("is true only for compliant and not_applicable", () => {
    const ready = SHARIAH_GATE_RESULTS.filter(isShariahReady);
    expect([...ready].sort()).toEqual(["compliant", "not_applicable"]);
  });
});

describe("showShariahUi", () => {
  it("hides only when disabled", () => {
    expect(showShariahUi("disabled")).toBe(false);
    expect(showShariahUi("optional")).toBe(true);
    expect(showShariahUi("mandatory")).toBe(true);
  });
});

describe("requestShariahReviewValue", () => {
  it("mandatory is always true", () => {
    expect(requestShariahReviewValue("mandatory", false, false)).toBe(true);
  });
  it("optional uses user value, else default", () => {
    expect(requestShariahReviewValue("optional", true, false)).toBe(false);
    expect(requestShariahReviewValue("optional", false, true)).toBe(true);
    expect(requestShariahReviewValue("optional", false)).toBe(false);
    expect(requestShariahReviewValue("optional", true, null)).toBe(true);
  });
  it("disabled sends true", () => {
    expect(requestShariahReviewValue("disabled", false, false)).toBe(true);
  });
});

describe("shariahDisplayStatus", () => {
  it("not_applicable is not_screened, never non_halal", () => {
    expect(shariahDisplayStatus("not_applicable", "non_halal")).toBe("not_screened");
  });
  it("maps gate results", () => {
    expect(shariahDisplayStatus("compliant", null)).toBe("halal");
    expect(shariahDisplayStatus("non_compliant", null)).toBe("non_halal");
    expect(shariahDisplayStatus("reviewing", null)).toBe("reviewing");
    expect(shariahDisplayStatus("required_missing", "halal")).toBe("none");
  });
  it("falls back to legacy status without a gate", () => {
    expect(shariahDisplayStatus(null, "halal")).toBe("halal");
    expect(shariahDisplayStatus(undefined, null)).toBe("none");
  });
});
