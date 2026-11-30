/**
 * Live safety for migrations that are merged but not yet applied through
 * Lovable (see docs/database-migrations.md). Pure: no I/O.
 *
 * PostgREST / PostgreSQL codes meaning "this function, table or column does
 * not exist (yet)":
 *   PGRST202  function not found in the schema cache
 *   PGRST205  table not found in the schema cache
 *   PGRST204  column not found in the schema cache
 *   42883     undefined_function
 *   42P01     undefined_table
 *   42703     undefined_column
 */
const MISSING_CODES = new Set(["PGRST202", "PGRST205", "PGRST204", "42883", "42P01", "42703"]);

/** Stable code the server functions throw when the database is behind the app. */
export const PENDING_DB_UPDATE = "PENDING_DB_UPDATE";

export function isMissingDbObject(error: unknown): boolean {
  if (!error || typeof error !== "object") return false;
  const code = (error as { code?: unknown }).code;
  return typeof code === "string" && MISSING_CODES.has(code);
}
