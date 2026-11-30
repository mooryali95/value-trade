/**
 * Market data: server-side reads. The ONE way the app loads a listed
 * instrument's market data (getPublicInstrument and the trade page's
 * getTradeInstrument both go through loadPublicInstrument).
 *
 * Private lockdown (roadmap-v2 Phase 1): reads run as the signed-in caller
 * (an injected client: context.supabase from requireMarketAuth, role
 * `authenticated`), never as anon. A caller without
 * a session gets the stable code AUTH_REQUIRED (the UI shows a sign-in
 * prompt). Server-only callers that have already authenticated the user
 * themselves (the investor assistant) pass their own client. The database
 * functions (public_*, SECURITY DEFINER) cover published instruments only
 * and return no user, order or trade ids. Failures are logged here (code
 * only) and surface as MARKET_DATA_UNAVAILABLE.
 */
import { AUTH_REQUIRED, isPermissionDenied, type MarketClient } from "./market-client.server";
import {
  bandReferenceOf,
  mapCandleRow,
  mapCompanyProfile,
  mapInstrumentDetailRow,
  mapInstrumentRow,
  mapRows,
  mapRulingRow,
  mapSummaryRow,
  mapTradeRow,
  type CandleInterval,
  type MarketOverview,
  type PublicCandle,
  type PublicCompanyProfile,
  type PublicInstrumentDetail,
  type PublicShariahRuling,
  type PublicTrade,
} from "./public-market.mappers";

/** Every loader takes the caller's client explicitly: no implicit anon or service-role fallback. */
function db(given: MarketClient): MarketClient {
  if (!given) throw new Error(AUTH_REQUIRED);
  return given;
}

function fail(op: string, error: { code?: string; message?: string } | null | undefined): never {
  // Permission denied = no signed-in caller reached the database as such.
  if (isPermissionDenied(error)) throw new Error(AUTH_REQUIRED);
  // A network failure has no PostgREST code: log the start of the message
  // (driver text, no user data) so the cause is visible.
  console.error(`[public-market] ${op} failed`, error?.code || error?.message?.slice(0, 80) || "unknown");
  throw new Error("MARKET_DATA_UNAVAILABLE");
}

export async function loadMarketOverview(given: MarketClient): Promise<MarketOverview> {
  const c = db(given);
  const [rows, summary] = await Promise.all([
    c.rpc("public_market_overview", {}),
    c.rpc("public_market_summary"),
  ]);
  if (rows.error) fail("overview", rows.error);
  if (summary.error) fail("summary", summary.error);
  const summaryRow = Array.isArray(summary.data) ? summary.data[0] : summary.data;
  return {
    instruments: mapRows(rows.data, mapInstrumentRow),
    summary: mapSummaryRow(summaryRow ?? null),
  };
}

/** A published instrument by slug or symbol (case-insensitive), or null. */
export async function loadPublicInstrument(
  slugOrSymbol: string,
  given: MarketClient,
): Promise<{ instrument: PublicInstrumentDetail; bandReference: number | null } | null> {
  const { data, error } = await db(given).rpc("public_instrument", { _slug: slugOrSymbol });
  if (error) fail("instrument", error);
  const row = Array.isArray(data) ? data[0] : data;
  if (!row) return null;
  const instrument = mapInstrumentDetailRow(row);
  return instrument ? { instrument, bandReference: bandReferenceOf(row) } : null;
}

export async function loadCandles(symbol: string, interval: CandleInterval, limit: number, given: MarketClient): Promise<PublicCandle[]> {
  const { data, error } = await db(given).rpc("public_candles", { _symbol: symbol, _interval: interval, _limit: limit });
  if (error) fail("candles", error);
  return mapRows(data, mapCandleRow);
}

export async function loadRecentTrades(symbol: string, limit: number, given: MarketClient): Promise<PublicTrade[]> {
  const { data, error } = await db(given).rpc("public_recent_trades", { _symbol: symbol, _limit: limit });
  if (error) fail("recent trades", error);
  return mapRows(data, mapTradeRow);
}

export async function loadShariahRulings(given: MarketClient): Promise<PublicShariahRuling[]> {
  const { data, error } = await db(given).rpc("public_shariah_rulings");
  if (error) fail("shariah rulings", error);
  return mapRows(data, mapRulingRow);
}

export async function loadCompanyProfile(id: string, given: MarketClient): Promise<PublicCompanyProfile | null> {
  const c = db(given);
  const [company, instruments] = await Promise.all([
    c.rpc("public_company_profile", { _id: id }),
    c.rpc("public_market_overview", { _company_id: id }),
  ]);
  if (company.error) fail("company profile", company.error);
  if (instruments.error) fail("company instruments", instruments.error);
  const row = Array.isArray(company.data) ? company.data[0] : company.data;
  return mapCompanyProfile(row ?? null, mapRows(instruments.data, mapInstrumentRow));
}
