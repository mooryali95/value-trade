import { readdirSync, readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import { ACTIONS, INSTITUTION_ROLES, ROLE_PERMISSIONS, canRole } from "./permissions";

const DIR = "supabase/migrations";
const read = (name: string) => readFileSync(`${DIR}/${name}`, "utf8");

function dbRoles(): string[] {
  const roles = new Set<string>();
  for (const f of readdirSync(DIR).sort()) {
    const sql = read(f);
    const create = sql.match(/CREATE TYPE public\.institution_role AS ENUM \(([^)]*)\)/);
    if (create) for (const m of create[1].matchAll(/'([^']+)'/g)) roles.add(m[1]);
    for (const m of sql.matchAll(/ALTER TYPE public\.institution_role ADD VALUE(?: IF NOT EXISTS)? '([^']+)'/g)) {
      roles.add(m[1]);
    }
  }
  return [...roles].sort();
}

function dbMatrix(): [string, string, string][] {
  const sql = read("20261201090100_role_permissions_matrix.sql");
  const start = sql.indexOf("INSERT INTO public.role_permissions");
  expect(start).toBeGreaterThan(-1);
  const block = sql.slice(start, sql.indexOf(";", start));
  return [...block.matchAll(/\('(app|institution|company)',\s*'([^']+)',\s*'([^']+)'\)/g)].map(
    (m) => [m[1], m[2], m[3]] as [string, string, string],
  );
}

describe("role/permission parity with migrations", () => {
  it("institution roles match the enum", () => {
    expect([...INSTITUTION_ROLES].sort()).toEqual(dbRoles());
  });

  it("matrix rows match ROLE_PERMISSIONS exactly", () => {
    const ts: string[] = [];
    for (const [scope, map] of Object.entries(ROLE_PERMISSIONS)) {
      for (const [role, actions] of Object.entries(map)) {
        for (const a of actions as readonly string[]) ts.push(`${scope}:${role}:${a}`);
      }
    }
    const db = dbMatrix().map((r) => r.join(":"));
    expect(db.length).toBeGreaterThan(0);
    expect([...ts].sort()).toEqual([...db].sort());
  });

  it("every DB action is a known ACTION and vice versa", () => {
    const dbActions = new Set(dbMatrix().map((r) => r[2]));
    expect([...dbActions].sort()).toEqual([...ACTIONS].sort());
  });
});

describe("canRole", () => {
  it("accepts any strings and denies unknowns", () => {
    expect(canRole(["member"], "kyc.verify")).toBe(false);
    expect(canRole(["compliance_officer"], "kyc.verify")).toBe(true);
    expect(canRole(["admin"], "kyc.verify")).toBe(false);
    expect(canRole(["platform_admin"], "eligibility_rules.publish")).toBe(true);
    expect(canRole(["owner", "weird"], "conflict.declare")).toBe(false);
    expect(canRole(["member"], "not.an.action")).toBe(false);
    expect(canRole(null, "conflict.declare")).toBe(false);
    expect(canRole([null, "member"], "conflict.declare")).toBe(true);
  });
});
