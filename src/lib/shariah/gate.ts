/**
 * Phase 2 Shariah gate result, mirroring public.shariah_gate() /
 * public.shariah_gate_symbol() (supabase/migrations/20261020090200_shariah_gate.sql).
 *
 * Types and pure helpers only: this module calls no RPC. The gate functions
 * are service_role-only and may not yet be applied on the live database.
 */
import { effectiveShariahRequired, shariahUiVisible, type ShariahMode } from "./settings";

export const SHARIAH_GATE_RESULTS = [
  "not_applicable",
  "required_missing",
  "compliant",
  "non_compliant",
  "reviewing",
] as const;

export type ShariahGateResult = (typeof SHARIAH_GATE_RESULTS)[number];

export function isShariahGateResult(value: unknown): value is ShariahGateResult {
  return (
    typeof value === "string" &&
    (SHARIAH_GATE_RESULTS as readonly string[]).includes(value)
  );
}

/** Listing/publish is blocked only when a required ruling is missing. */
export function shariahGateBlocksPublish(result: ShariahGateResult): boolean {
  return result === "required_missing";
}

/** Approval is blocked when the ruling is missing, non-compliant or under review. */
export function shariahGateBlocksApproval(result: ShariahGateResult): boolean {
  return (
    result === "required_missing" ||
    result === "non_compliant" ||
    result === "reviewing"
  );
}

/**
 * One readiness mapping, mirroring the DB (20261101090000): a gate of
 * "compliant" or "not_applicable" is ready; anything else is not.
 */
export function isShariahReady(result: ShariahGateResult): boolean {
  return result === "compliant" || result === "not_applicable";
}

/** Shariah UI is shown unless the institution's mode is "disabled". */
export function showShariahUi(mode: ShariahMode): boolean {
  return shariahUiVisible(mode);
}

/**
 * shariah_required to send with a new submission. mandatory: true; optional:
 * the user's choice, else the institution default; disabled: true (the gate
 * already returns not_applicable from the mode and the DB guard forces true).
 */
export function requestShariahReviewValue(
  mode: ShariahMode,
  defaultRequired: boolean,
  userValue?: boolean | null,
): boolean {
  return effectiveShariahRequired(mode, userValue ?? undefined, defaultRequired);
}

export { shariahDisplayStatus, type ShariahDisplayStatus } from "./settings";
