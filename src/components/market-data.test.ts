import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

// The route loader must never hold a page hostage to a slow or failing
// database, and must never read market data on the server or as an
// anonymous visitor: the platform is internal-only (roadmap-v2 Phase 1).

const getMarketOverview = vi.fn();
vi.mock("@/lib/market/public-market.functions", () => ({ getMarketOverview: () => getMarketOverview() }));
vi.mock("@tanstack/react-router", () => ({ Link: () => null, useRouterState: vi.fn() }));
vi.mock("@tanstack/react-query", () => ({ useQuery: vi.fn() }));
vi.mock("@tanstack/react-start", () => ({ useServerFn: vi.fn() }));
vi.mock("@/hooks/use-signed-in", () => ({ useSignedIn: () => null }));
vi.mock("@/integrations/supabase/client", () => ({
  supabase: { auth: { getSession: async () => ({ data: { session: null } }) } },
}));

const { loadOverviewOrNull, OVERVIEW_LOADER_TIMEOUT_MS } = await import("./market-data");

const signedIn = async () => true;
const anonymous = async () => false;

describe("loadOverviewOrNull", () => {
  beforeEach(() => {
    vi.stubGlobal("window", {});
  });
  afterEach(() => {
    getMarketOverview.mockReset();
    vi.useRealTimers();
    vi.unstubAllGlobals();
  });

  it("returns the overview for a signed-in browser", async () => {
    const overview = { instruments: [], summary: null };
    getMarketOverview.mockResolvedValue(overview);
    await expect(loadOverviewOrNull(undefined, signedIn)).resolves.toBe(overview);
  });

  it("returns null on the server render without calling the database", async () => {
    vi.unstubAllGlobals();
    expect(typeof window).toBe("undefined");
    await expect(loadOverviewOrNull(undefined, signedIn)).resolves.toBeNull();
    expect(getMarketOverview).not.toHaveBeenCalled();
  });

  it("returns null without a session and never calls the database", async () => {
    await expect(loadOverviewOrNull(undefined, anonymous)).resolves.toBeNull();
    await expect(loadOverviewOrNull()).resolves.toBeNull();
    expect(getMarketOverview).not.toHaveBeenCalled();
  });

  it("swallows AUTH_REQUIRED", async () => {
    getMarketOverview.mockRejectedValue(Object.assign(new Error("AUTH_REQUIRED"), { code: "AUTH_REQUIRED" }));
    await expect(loadOverviewOrNull(undefined, signedIn)).resolves.toBeNull();
  });

  it("returns null when the database call fails", async () => {
    getMarketOverview.mockRejectedValue(new Error("MARKET_DATA_UNAVAILABLE"));
    await expect(loadOverviewOrNull(undefined, signedIn)).resolves.toBeNull();
  });

  it("returns null once the timeout passes instead of waiting on a slow database", async () => {
    vi.useFakeTimers();
    getMarketOverview.mockReturnValue(new Promise(() => {}));
    const result = loadOverviewOrNull(undefined, signedIn);
    await vi.advanceTimersByTimeAsync(OVERVIEW_LOADER_TIMEOUT_MS);
    await expect(result).resolves.toBeNull();
  });
});
