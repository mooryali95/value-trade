import { readdirSync, readFileSync, statSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";

// The investor assistant must never be able to reach KYC / eligibility / compliance data.
const FORBIDDEN = [/lib\/eligibility(\/|["'])/, /lib\/admin\/compliance/];

function files(dir: string): string[] {
  return readdirSync(dir).flatMap((n) => {
    const p = join(dir, n);
    return statSync(p).isDirectory() ? files(p) : /\.(ts|tsx)$/.test(n) ? [p] : [];
  });
}

describe("assistant has no PII imports", () => {
  it("never imports eligibility or compliance modules", () => {
    const offenders: string[] = [];
    for (const f of files("src/lib/assistant")) {
      if (f.endsWith("no-pii-imports.test.ts")) continue;
      const src = readFileSync(f, "utf8");
      for (const m of src.matchAll(/(?:from|import\()\s*["']([^"']+)["']/g)) {
        if (FORBIDDEN.some((re) => re.test(`${m[1]}"`))) offenders.push(`${f}: ${m[1]}`);
      }
    }
    expect(offenders).toEqual([]);
  });
});
