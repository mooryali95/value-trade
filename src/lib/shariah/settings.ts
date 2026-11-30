import type { ShariahGateResult } from "./gate";

/**
 * Per-institution Shariah settings (public.institution_shariah_settings,
 * 20261020090100). Types and pure helpers only.
 */
export const SHARIAH_MODES = ["disabled", "optional", "mandatory"] as const;
export type ShariahMode = (typeof SHARIAH_MODES)[number];

export const SHARIAH_TRADING_EFFECTS = ["block_buys", "none"] as const;
export type ShariahTradingEffect = (typeof SHARIAH_TRADING_EFFECTS)[number];

export type ShariahSettings = {
  mode: ShariahMode;
  defaultRequired: boolean;
  rescreenIntervalMonths: number;
  tradingEffect: ShariahTradingEffect;
};

/** Pre-Phase-2 behavior; used whenever the settings cannot be read. */
export const MANDATORY_SHARIAH_SETTINGS: ShariahSettings = {
  mode: "mandatory",
  defaultRequired: true,
  rescreenIntervalMonths: 12,
  tradingEffect: "block_buys",
};

export function isShariahMode(v: unknown): v is ShariahMode {
  return typeof v === "string" && (SHARIAH_MODES as readonly string[]).includes(v);
}

/** A raw settings row -> settings; anything malformed falls back to mandatory. */
export function settingsFromRow(row: unknown): ShariahSettings {
  if (!row || typeof row !== "object") return MANDATORY_SHARIAH_SETTINGS;
  const r = row as Record<string, unknown>;
  const months = Number(r.rescreen_interval_months);
  return {
    mode: isShariahMode(r.mode) ? r.mode : "mandatory",
    defaultRequired: typeof r.default_required === "boolean" ? r.default_required : true,
    rescreenIntervalMonths: Number.isInteger(months) && months >= 1 && months <= 60 ? months : 12,
    tradingEffect: r.trading_effect === "none" ? "none" : "block_buys",
  };
}

/** Shariah UI (rulings, pills, review copy) is hidden when the mode is disabled. */
export function shariahUiVisible(mode: ShariahMode): boolean {
  return mode !== "disabled";
}

/** The issuer's "Request Shariah review" toggle exists only in optional mode. */
export function shariahReviewToggleVisible(mode: ShariahMode): boolean {
  return mode === "optional";
}

/** The shariah_required value a new submission gets (mirrors the DB guard, 20261101090050). */
export function effectiveShariahRequired(mode: ShariahMode, requested: boolean | undefined, defaultRequired: boolean): boolean {
  if (mode === "optional") return requested ?? defaultRequired;
  return true;
}

/**
 * Display status of an instrument. "not_screened" (no review applies: Shariah
 * disabled, or review not requested) is its own label and is never shown as
 * non-compliant.
 */
export type ShariahDisplayStatus = "halal" | "non_halal" | "reviewing" | "none" | "not_screened";

export function shariahDisplayStatus(
  gate: ShariahGateResult | null | undefined,
  legacy: "halal" | "non_halal" | "reviewing" | null,
): ShariahDisplayStatus {
  if (gate === "not_applicable") return "not_screened";
  if (gate === "compliant") return "halal";
  if (gate === "non_compliant") return "non_halal";
  if (gate === "reviewing") return "reviewing";
  if (gate === "required_missing") return "none";
  return legacy ?? "none";
}

export type SettingsInput = {
  institutionId: string;
  nameAr: string;
  nameEn: string;
  mode: ShariahMode;
  defaultRequired: boolean;
  rescreenIntervalMonths: number;
  tradingEffect: ShariahTradingEffect;
};

/** Client-side validation; the RPC validates again. Returns a stable code or null. */
export function validateSettingsInput(v: SettingsInput): string | null {
  if (!v.nameAr.trim() || !v.nameEn.trim() || v.nameAr.length > 160 || v.nameEn.length > 160) return "INVALID_NAME";
  if (!isShariahMode(v.mode)) return "INVALID_MODE";
  if (!Number.isInteger(v.rescreenIntervalMonths) || v.rescreenIntervalMonths < 1 || v.rescreenIntervalMonths > 60)
    return "INVALID_INTERVAL";
  if (!(SHARIAH_TRADING_EFFECTS as readonly string[]).includes(v.tradingEffect)) return "INVALID_TRADING_EFFECT";
  return null;
}

/** True when a save moves the institution out of mandatory Shariah governance. */
export function leavingMandatory(from: ShariahMode, to: ShariahMode): boolean {
  return from === "mandatory" && to !== "mandatory";
}
