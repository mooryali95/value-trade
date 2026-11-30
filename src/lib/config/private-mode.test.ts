import { describe, expect, it } from "vitest";
import {
  isPrivateGatedPath,
  isPrivateMode,
  parsePrivateMode,
  privateModeDecision,
  privateRobotsValue,
  robotsTxtBody,
  showNavLink,
  sitemapStaticPaths,
} from "./private-mode";

describe("parsePrivateMode", () => {
  it("defaults to OFF", () => {
    for (const v of [undefined, null, "", "false", "0", "off", "nope", 1]) {
      expect(parsePrivateMode(v)).toBe(false);
    }
  });
  it("accepts explicit truthy values", () => {
    for (const v of ["true", "TRUE", " 1 ", "on", "yes", true]) expect(parsePrivateMode(v)).toBe(true);
  });
  it("is unconditionally ON (internal-only platform), whatever the env says", () => {
    expect(isPrivateMode()).toBe(true);
    process.env["VITE_PRIVATE_MODE"] = "false";
    expect(isPrivateMode()).toBe(true);
    delete process.env["VITE_PRIVATE_MODE"];
  });
});

describe("isPrivateGatedPath", () => {
  it.each(["/market", "/market/", "/market/acme", "/trade/ACME", "/company/123", "/shariah", "/market?class=fund"])(
    "gates %s",
    (p) => expect(isPrivateGatedPath(p)).toBe(true),
  );
  it.each([
    "/",
    "/auth",
    "/request-access",
    "/legal/terms",
    "/marketing",
    "/trade",
    "/company/settings",
    "/company/submit",
    "/company/audit",
    "/company/submissions",
    "/shariah/review",
    "/portfolio",
  ])("does not gate %s", (p) => expect(isPrivateGatedPath(p)).toBe(false));
});

describe("privateModeDecision", () => {
  it("always allows when disabled", () => {
    expect(privateModeDecision({ enabled: false, pathname: "/market", signedIn: false })).toBe("allow");
    expect(privateModeDecision({ enabled: false, pathname: "/trade/X", signedIn: null })).toBe("allow");
  });
  it("redirects anonymous visitors on gated paths", () => {
    expect(privateModeDecision({ enabled: true, pathname: "/market/x", signedIn: false })).toBe("redirect");
  });
  it("waits while the session is unknown", () => {
    expect(privateModeDecision({ enabled: true, pathname: "/shariah", signedIn: null })).toBe("wait");
  });
  it("allows members and non-gated paths", () => {
    expect(privateModeDecision({ enabled: true, pathname: "/market", signedIn: true })).toBe("allow");
    expect(privateModeDecision({ enabled: true, pathname: "/", signedIn: false })).toBe("allow");
  });
});

describe("nav, sitemap, robots", () => {
  it("hides market links for anonymous visitors only when enabled", () => {
    expect(showNavLink("/market", false, false)).toBe(true);
    expect(showNavLink("/market", false, true)).toBe(false);
    expect(showNavLink("/market", null, true)).toBe(false);
    expect(showNavLink("/market", true, true)).toBe(true);
    expect(showNavLink("/", false, true)).toBe(true);
  });
  it("trims the sitemap to landing + legal", () => {
    expect(sitemapStaticPaths(false)).toContain("/market");
    const priv = sitemapStaticPaths(true);
    expect(priv).not.toContain("/market");
    expect(priv).not.toContain("/shariah");
    expect(priv[0]).toBe("/");
    expect(priv.every((p) => p === "/" || p.startsWith("/legal/"))).toBe(true);
  });
  it("emits noindex only when enabled", () => {
    expect(privateRobotsValue(false)).toBeNull();
    expect(privateRobotsValue(true)).toBe("noindex, nofollow");
  });
  it("noindex is always on because private mode is unconditional", () => {
    expect(isPrivateMode()).toBe(true);
    expect(privateRobotsValue(isPrivateMode())).toBe("noindex, nofollow");
  });
  it("robots.txt disallows every gated path and points at the sitemap", () => {
    const txt = robotsTxtBody("https://example.test");
    for (const p of ["/market", "/trade/", "/company/", "/shariah", "/api/", "/auth"]) {
      expect(txt).toContain(`Disallow: ${p}`);
    }
    expect(txt).toContain("Allow: /legal/");
    expect(txt).toContain("Sitemap: https://example.test/sitemap.xml");
  });
});

describe("sitemap route", () => {
  it("has no database client or brands read", async () => {
    const { readFileSync } = await import("node:fs");
    const src = readFileSync("src/routes/sitemap[.]xml.ts", "utf8");
    expect(src).not.toMatch(/supabase-js|createClient|\.from\(/);
    expect(src).toContain("sitemapStaticPaths(true)");
  });
});
