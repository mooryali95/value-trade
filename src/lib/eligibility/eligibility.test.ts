import { readFileSync } from "node:fs";
import { beforeEach, describe, expect, it, vi } from "vitest";

/**
 * Phase 3 server functions: eligibility self-view, conflict declarations and
 * the compliance section. Covers live safety (PENDING_DB_UPDATE when the
 * migrations are not applied), can() failing closed, and the rate limit.
 */

const INST = "11111111-1111-4111-8111-111111111111";
const OTHER = "22222222-2222-4222-8222-222222222222";
const USER = "33333333-3333-4333-8333-333333333333";
const CONFLICT_ID = "44444444-4444-4444-8444-444444444444";
const ME = "55555555-5555-4555-8555-555555555555";

type Res = { data: unknown; error: unknown };
const state: {
  rpc: Record<string, (args: Record<string, unknown>) => Res>;
  adminRpc: Record<string, (args: Record<string, unknown>) => Res>;
  tables: Record<string, Res>;
  adminTables: Record<string, Res>;
  rateOk: boolean;
} = { rpc: {}, adminRpc: {}, tables: {}, adminTables: {}, rateOk: true };
const calls = { rpc: [] as { name: string; args: unknown }[], adminRpc: [] as { name: string; args: unknown }[] };

function query(res: Res | undefined) {
  const r = res ?? { data: [], error: null };
  const q: Record<string, unknown> = {};
  for (const m of ["select", "eq", "in", "order", "limit"]) q[m] = () => q;
  q.then = (resolve: (v: Res) => unknown, reject?: (e: unknown) => unknown) => Promise.resolve(r).then(resolve, reject);
  return q;
}

const missingFn = { code: "PGRST202", message: "Could not find the function" };
const missingTable = { code: "PGRST205", message: "Could not find the table" };

const supabaseMock = {
  from: (t: string) => query(state.tables[t]),
  rpc: async (name: string, args: Record<string, unknown>) => {
    calls.rpc.push({ name, args });
    const h = state.rpc[name];
    return h ? h(args) : { data: null, error: missingFn };
  },
};
const supabaseAdmin = {
  from: (t: string) => query(state.adminTables[t]),
  rpc: async (name: string, args: Record<string, unknown>) => {
    calls.adminRpc.push({ name, args });
    const h = state.adminRpc[name];
    return h ? h(args) : { data: null, error: missingFn };
  },
};

vi.mock("@/integrations/supabase/auth-middleware", () => ({
  requireSupabaseAuth: { _middleware: true, server: () => ({}) },
}));
vi.mock("@/integrations/supabase/client.server", () => ({ supabaseAdmin }));
vi.mock("@/lib/security/rate-limit.server", () => ({ checkRateLimit: vi.fn(async () => state.rateOk) }));
vi.mock("@tanstack/react-start", () => ({
  createServerFn: () => {
    const api: Record<string, unknown> = {
      middleware() { return api; },
      inputValidator(v: (i: unknown) => unknown) { api._validator = v; return api; },
      handler(h: (ctx: { data: unknown; context: unknown }) => unknown) {
        return async (input?: { data?: unknown }) => {
          const validator = api._validator as ((i: unknown) => unknown) | undefined;
          const data = validator ? validator(input?.data) : input?.data;
          return h({ data, context: { supabase: supabaseMock, userId: ME, claims: { sub: ME } } });
        };
      },
    };
    return api;
  },
}));

import {
  CONFLICT_RELATIONSHIPS,
  declareConflict,
  getMyEligibility,
  listMyConflicts,
  parseEligibility,
  rpcErrorCode,
  withdrawConflict,
} from "./eligibility.functions";
import {
  adminRpcErrorCode,
  canResult,
  COMPLIANCE_ACTIONS,
  getMyCompliancePermissions,
  listInvestorProfiles,
  setInvestorKyc,
} from "@/lib/admin/compliance.functions";
import { checkRateLimit } from "@/lib/security/rate-limit.server";

const call = <T,>(fn: (i: never) => Promise<T>, data?: unknown) => fn({ data } as never);

beforeEach(() => {
  state.rpc = {};
  state.adminRpc = {};
  state.tables = {};
  state.adminTables = {};
  state.rateOk = true;
  calls.rpc.length = 0;
  calls.adminRpc.length = 0;
  vi.mocked(checkRateLimit).mockClear();
});

describe("pure helpers", () => {
  it("maps missing objects to PENDING_DB_UPDATE and known codes through", () => {
    expect(rpcErrorCode(missingFn)).toBe("PENDING_DB_UPDATE");
    expect(rpcErrorCode({ code: "42P01" })).toBe("PENDING_DB_UPDATE");
    expect(rpcErrorCode({ code: "P0001", message: "FORBIDDEN" })).toBe("FORBIDDEN");
    expect(rpcErrorCode({ code: "23514", message: "violates check" })).toBe("INVALID_INPUT");
    expect(rpcErrorCode({ code: "XX000", message: "boom" })).toBeNull();
    expect(adminRpcErrorCode({ code: "42883" })).toBe("PENDING_DB_UPDATE");
    expect(adminRpcErrorCode({ message: "SELF_ACTION_FORBIDDEN" })).toBe("SELF_ACTION_FORBIDDEN");
  });

  it("parseEligibility fails closed on malformed input", () => {
    expect(parseEligibility(null)).toEqual({ eligible: false, code: "NOT_ELIGIBLE", reasons: [] });
    expect(parseEligibility({ eligible: "yes" }).eligible).toBe(false);
    expect(parseEligibility({ eligible: false, code: "NOT_MEMBER" })).toMatchObject({ code: "NOT_MEMBER", reasons: [] });
  });

  it("canResult is true only for a literal true with no error", () => {
    expect(canResult({ data: true, error: null })).toBe(true);
    expect(canResult({ data: "true", error: null })).toBe(false);
    expect(canResult({ data: true, error: { code: "x" } })).toBe(false);
    expect(canResult(null)).toBe(false);
  });

  it("conflict relationships mirror the database CHECK", () => {
    const sql = readFileSync("supabase/migrations/20261201090200_investor_profiles_eligibility.sql", "utf8");
    const m = sql.match(/relationship IN \(([^)]*)\)/);
    expect(m).not.toBeNull();
    const fromSql = [...m![1].matchAll(/'([a-z_]+)'/g)].map((x) => x[1]);
    expect([...CONFLICT_RELATIONSHIPS].sort()).toEqual(fromSql.sort());
  });

  it("compliance actions exist in the role_permissions seed", () => {
    const sql = readFileSync("supabase/migrations/20261201090100_role_permissions_matrix.sql", "utf8");
    for (const a of COMPLIANCE_ACTIONS) expect(sql).toContain(`'${a}'`);
  });
});

describe("getMyEligibility", () => {
  it("returns pendingDbUpdate when get_my_eligibility is missing", async () => {
    state.tables.institution_members = { data: [{ institution_id: INST }], error: null };
    await expect(call(getMyEligibility)).resolves.toEqual({ pendingDbUpdate: true, entries: [] });
  });

  it("returns pendingDbUpdate when the membership table is missing", async () => {
    state.tables.institution_members = { data: null, error: missingTable };
    await expect(call(getMyEligibility)).resolves.toEqual({ pendingDbUpdate: true, entries: [] });
  });

  it("calls get_my_eligibility per membership without passing a user id", async () => {
    state.tables.institution_members = { data: [{ institution_id: INST }], error: null };
    state.rpc.get_my_eligibility = () => ({
      data: { eligible: false, code: "NOT_ELIGIBLE", reasons: ["KYC_PENDING"], rule_version: 1, caps: null },
      error: null,
    });
    const res = await call(getMyEligibility);
    expect(res.pendingDbUpdate).toBe(false);
    expect(res.entries[0]).toMatchObject({ institutionId: INST, result: { eligible: false, reasons: ["KYC_PENDING"] } });
    expect(calls.rpc).toEqual([{ name: "get_my_eligibility", args: { _inst: INST } }]);
  });
});

describe("conflict declarations", () => {
  it("listMyConflicts degrades when the table is missing", async () => {
    state.tables.conflict_declarations = { data: null, error: missingTable };
    await expect(call(listMyConflicts)).resolves.toEqual({ pendingDbUpdate: true, conflicts: [] });
  });

  it("declareConflict is rate limited before touching the database", async () => {
    state.rateOk = false;
    await expect(
      call(declareConflict, { institutionId: INST, companyId: null, counterparty: "Acme", relationship: "advisor" }),
    ).rejects.toThrow(/^RATE_LIMITED$/);
    expect(calls.rpc).toHaveLength(0);
    expect(vi.mocked(checkRateLimit).mock.calls[0][0]).toBe(`conflict-declare:${ME}`);
  });

  it("declareConflict rejects bad input and needs a company or counterparty", async () => {
    await expect(call(declareConflict, { institutionId: INST, relationship: "advisor" })).rejects.toThrow(/^INVALID_INPUT$/);
    await expect(
      call(declareConflict, { institutionId: INST, counterparty: "x", relationship: "lover" }),
    ).rejects.toThrow(/^INVALID_INPUT$/);
  });

  it("declareConflict maps a missing RPC to PENDING_DB_UPDATE", async () => {
    await expect(
      call(declareConflict, { institutionId: INST, counterparty: "Acme", relationship: "advisor" }),
    ).rejects.toThrow(/^PENDING_DB_UPDATE$/);
  });

  it("declareConflict passes only the declared fields (user comes from auth.uid())", async () => {
    state.rpc.declare_conflict = () => ({ data: CONFLICT_ID, error: null });
    const res = await call(declareConflict, { institutionId: INST, counterparty: " Acme ", relationship: "family" });
    expect(res).toEqual({ id: CONFLICT_ID });
    expect(calls.rpc[0].args).toEqual({
      _inst: INST, _company: null, _counterparty: "Acme", _relationship: "family", _details: null,
    });
  });

  it("withdrawConflict maps known codes and missing RPCs", async () => {
    state.rpc.withdraw_conflict = () => ({ data: null, error: { code: "P0001", message: "FORBIDDEN" } });
    await expect(call(withdrawConflict, { id: CONFLICT_ID })).rejects.toThrow(/^FORBIDDEN$/);
    delete state.rpc.withdraw_conflict;
    await expect(call(withdrawConflict, { id: CONFLICT_ID })).rejects.toThrow(/^PENDING_DB_UPDATE$/);
    state.rpc.withdraw_conflict = () => ({ data: true, error: null });
    await expect(call(withdrawConflict, { id: CONFLICT_ID })).resolves.toEqual({ withdrawn: true });
  });
});

describe("compliance permissions and actions", () => {
  beforeEach(() => {
    state.rpc.has_role = () => ({ data: false, error: null });
    state.adminTables.institution_members = { data: [{ institution_id: INST }, { institution_id: OTHER }], error: null };
    state.adminTables.institutions = {
      data: [{ id: INST, name_ar: "أ", name_en: "A" }, { id: OTHER, name_ar: "ب", name_en: "B" }],
      error: null,
    };
  });

  it("treats a missing can() as false and hides the tab", async () => {
    const res = await call(getMyCompliancePermissions);
    expect(res).toEqual({ canView: false, pendingDbUpdate: false, institutions: [] });
  });

  it("returns false on any error instead of throwing", async () => {
    state.adminTables.institutions = { data: null, error: { code: "XX000", message: "boom" } };
    state.rpc.can = () => ({ data: true, error: null });
    await expect(call(getMyCompliancePermissions)).resolves.toMatchObject({ canView: false });
  });

  it("lists only institutions where can('compliance.view') is true", async () => {
    state.rpc.can = (a) => ({ data: a._inst === INST, error: null });
    const res = await call(getMyCompliancePermissions);
    expect(res.canView).toBe(true);
    expect(res.institutions.map((i) => i.institutionId)).toEqual([INST]);
    expect(res.institutions[0].actions["kyc.verify"]).toBe(true);
  });

  it("listInvestorProfiles is FORBIDDEN without can() and never calls the admin RPC", async () => {
    state.rpc.can = () => ({ data: false, error: null });
    await expect(call(listInvestorProfiles, { institutionId: INST })).rejects.toThrow(/^FORBIDDEN$/);
    expect(calls.adminRpc).toHaveLength(0);
  });

  it("listInvestorProfiles maps a missing admin RPC to PENDING_DB_UPDATE", async () => {
    state.rpc.can = () => ({ data: true, error: null });
    await expect(call(listInvestorProfiles, { institutionId: INST })).rejects.toThrow(/^PENDING_DB_UPDATE$/);
  });

  it("setInvestorKyc rejects self-verification before any call", async () => {
    await expect(
      call(setInvestorKyc, { institutionId: INST, userId: ME, status: "rejected" }),
    ).rejects.toThrow(/^SELF_ACTION_FORBIDDEN$/);
    expect(calls.rpc).toHaveLength(0);
  });

  it("setInvestorKyc requires an expiry when verifying and passes the actor", async () => {
    state.rpc.can = () => ({ data: true, error: null });
    await expect(
      call(setInvestorKyc, { institutionId: INST, userId: USER, status: "verified" }),
    ).rejects.toThrow(/^INVALID_INPUT$/);
    state.adminRpc.admin_set_investor_kyc = () => ({ data: { ok: true }, error: null });
    await call(setInvestorKyc, {
      institutionId: INST, userId: USER, status: "verified", expiresAt: "2027-12-01T00:00:00Z",
    });
    expect(calls.adminRpc[0]).toMatchObject({
      name: "admin_set_investor_kyc",
      args: { _inst: INST, _actor: ME, _user: USER, _status: "verified" },
    });
  });
});
