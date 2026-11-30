/**
 * Live-safety helpers for RPCs/tables added by migrations that may not be
 * applied yet on the live database. Pure: no I/O.
 */
import { isMissingDbObject } from "@/lib/db/missing-object";

const RPC_CODES = new Set(["PGRST202", "42883"]);

function codeOf(error: unknown): string | null {
  if (!error || typeof error !== "object") return null;
  const code = (error as { code?: unknown }).code;
  return typeof code === "string" ? code : null;
}

/** True when the called function does not exist (yet): PGRST202 / 42883. */
export function isMissingRpcError(error: unknown): boolean {
  const code = codeOf(error);
  return code !== null && RPC_CODES.has(code);
}

/** True for any missing function, table or column (schema behind the app). */
export function isMissingSchemaError(error: unknown): boolean {
  return isMissingDbObject(error);
}
