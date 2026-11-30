/**
 * Private mode (pilot): when ON, the public market surface is for signed-in
 * members only. Anonymous visitors are sent to /auth from the gated routes,
 * the market links are hidden from them, the sitemap shrinks to the landing
 * page plus legal pages, and every response carries noindex.
 *
 * UNCONDITIONAL since roadmap-v2 Phase 1: the platform is internal-only, so
 * isPrivateMode() always returns true and no env value can switch it off.
 * parsePrivateMode is kept for tooling that still reads VITE_PRIVATE_MODE.
 *
 * Limitation: the session lives in the browser, so the redirect runs after
 * hydration (same pattern as the `_authenticated` layout). Independently of
 * this flag, market reads now run as the signed-in user
 * (src/lib/market/market-client.server.ts) and anonymous callers get
 * AUTH_REQUIRED (a sign-in prompt); 20261015090000_private_lockdown_anon.sql
 * then removes every anon grant at the database (roadmap-v2 Phase 1).
 */

const TRUTHY = new Set(["1", "true", "on", "yes"]);

/** Parse a raw env value; anything but an explicit truthy string is OFF. */
export function parsePrivateMode(raw: unknown): boolean {
  if (typeof raw === "boolean") return raw;
  if (typeof raw !== "string") return false;
  return TRUTHY.has(raw.trim().toLowerCase());
}

/** Always true: the platform is internal-only (roadmap-v2 Phase 1). */
export function isPrivateMode(): boolean {
  return true;
}

/** Exact public paths gated by private mode. */
const GATED_EXACT = ["/market", "/shariah"];
/** Gated prefixes (dynamic segments): /market/$slug, /trade/$symbol, /company/$id. */
const GATED_PREFIXES = ["/market/", "/trade/", "/company/"];
/**
 * Signed-in pages under /company/* that already have their own guard and
 * must not be treated as the public company profile.
 */
const COMPANY_PRIVATE = new Set(["audit", "settings", "submissions", "submit"]);

function normalize(pathname: string): string {
  const p = pathname.split(/[?#]/)[0] || "/";
  return p.length > 1 && p.endsWith("/") ? p.slice(0, -1) : p;
}

/** True when the path is part of the public market surface private mode hides. */
export function isPrivateGatedPath(pathname: string): boolean {
  const p = normalize(pathname);
  if (GATED_EXACT.includes(p)) return true;
  if (p.startsWith("/company/")) {
    const seg = p.slice("/company/".length).split("/")[0] ?? "";
    return seg.length > 0 && !COMPANY_PRIVATE.has(seg);
  }
  // /shariah/review is a signed-in page with its own guard.
  return GATED_PREFIXES.some((pre) => pre !== "/company/" && p.startsWith(pre) && p.length > pre.length);
}

export type PrivateModeDecision = "allow" | "redirect" | "wait";

/**
 * What to do with a page view.
 * - enabled=false: always "allow" (default; current behaviour).
 * - non-gated path: "allow".
 * - gated path, session unknown (null): "wait" (render nothing sensitive yet is
 *   the caller's choice; we never redirect before the session is known).
 * - gated path, signed in: "allow"; anonymous: "redirect".
 */
export function privateModeDecision(input: {
  enabled: boolean;
  pathname: string;
  signedIn: boolean | null;
}): PrivateModeDecision {
  if (!input.enabled || !isPrivateGatedPath(input.pathname)) return "allow";
  if (input.signedIn === null) return "wait";
  return input.signedIn ? "allow" : "redirect";
}

/** Whether a nav link to `to` is shown. */
export function showNavLink(to: string, signedIn: boolean | null, enabled: boolean): boolean {
  if (!enabled || signedIn === true) return true;
  return !isPrivateGatedPath(to);
}

/** Static sitemap paths: landing + legal only when private. */
export function sitemapStaticPaths(enabled: boolean): string[] {
  const legal = [
    "/legal/terms",
    "/legal/risk",
    "/legal/privacy",
    "/legal/shariah-disclosures",
    "/legal/cookies",
  ];
  return enabled ? ["/", ...legal] : ["/", "/market", "/shariah", ...legal];
}

/** robots meta / X-Robots-Tag value when private, else null. */
export function privateRobotsValue(enabled: boolean): string | null {
  return enabled ? "noindex, nofollow" : null;
}

/** Paths crawlers must not visit: gated market surface plus signed-in areas. */
export const ROBOTS_DISALLOW = [
  "/admin",
  "/api/",
  "/auth",
  "/company/",
  "/dashboard",
  "/docs",
  "/invite/",
  "/join",
  "/lovable/",
  "/market",
  "/portfolio",
  "/shariah",
  "/trade/",
  "/unsubscribe",
] as const;

/** robots.txt body: landing + legal stay crawlable, everything gated is disallowed. */
export function robotsTxtBody(origin: string): string {
  return [
    "User-agent: *",
    "Allow: /$",
    "Allow: /legal/",
    ...ROBOTS_DISALLOW.map((p) => `Disallow: ${p}`),
    "",
    `Sitemap: ${origin}/sitemap.xml`,
    "",
  ].join("\n");
}
