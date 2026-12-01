import { useServerFn } from "@tanstack/react-start";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useId, useState } from "react";
import { toast } from "sonner";
import { LiveRegion } from "@/components/live-region";
import { useI18n, type Key } from "@/lib/i18n";
import { errorCode, useErrorMessage } from "@/hooks/use-error-message";
import { PENDING_DB_UPDATE } from "@/lib/db/missing-object";
import { formatDay } from "@/lib/account/dates";
import {
  listConflictDeclarations,
  listInvestorProfiles,
  setInvestorCategory,
  setInvestorKyc,
  type CompliancePermissionsView,
  type InstitutionPermissions,
  type InvestorProfileRow,
} from "@/lib/admin/compliance.functions";
import {
  INVESTOR_CATEGORIES,
  KYC_NOTE_MAX,
  KYC_STATUSES,
  type InvestorCategory,
  type KycStatus,
} from "@/lib/eligibility/settings";
import type { ConflictRelationship } from "@/lib/eligibility/eligibility.functions";
import {
  ADMIN_ERROR_KEYS,
  CATEGORY_KEY,
  EligibilityRulesForm,
  PlaceholderBadge,
} from "@/components/admin/eligibility-rules-form";

/**
 * Compliance tab inside /admin/investors (Phase 3; no new route). Rendered
 * only when the server-side can('compliance.view') result is true for at
 * least one institution. Every write goes through a service-role RPC that
 * re-checks the actor and writes audit_log in the same transaction.
 * KYC documents are never handled here (no uploads, no PII sent to the AI
 * assistant). Eligibility is shown read-only; it is not enforced on trading.
 */

const KYC_KEY: Record<KycStatus, Key> = {
  pending: "cmp_kyc_pending",
  verified: "cmp_kyc_verified",
  rejected: "cmp_kyc_rejected",
  expired: "cmp_kyc_expired",
};

const RELATIONSHIP_KEY: Record<ConflictRelationship, Key> = {
  employee: "cmp_rel_employee",
  founder: "cmp_rel_founder",
  director: "cmp_rel_director",
  advisor: "cmp_rel_advisor",
  family: "cmp_rel_family",
  shareholder: "cmp_rel_shareholder",
  supplier: "cmp_rel_supplier",
  other: "cmp_rel_other",
};

const isKyc = (s: string): s is KycStatus => (KYC_STATUSES as readonly string[]).includes(s);
const isCategory = (s: string | null): s is InvestorCategory =>
  s !== null && (INVESTOR_CATEGORIES as readonly string[]).includes(s);
const shortId = (id: string) => `${id.slice(0, 8)}…`;

export function CompliancePanel({ permissions }: { permissions: CompliancePermissionsView }) {
  const { t, lang } = useI18n();
  const ids = useId();
  const [instId, setInstId] = useState(permissions.institutions[0]?.institutionId ?? "");
  const inst = permissions.institutions.find((i) => i.institutionId === instId) ?? permissions.institutions[0];
  if (!inst) return null;

  return (
    <div className="space-y-6">
      <div>
        <h2 className="text-sm font-semibold">{t("cmp_title")}</h2>
        <p className="mt-1 text-xs text-muted-foreground">{t("cmp_desc")}</p>
        <p className="mt-1 text-xs text-muted-foreground">{t("cmp_notEnforced")}</p>
      </div>
      {permissions.institutions.length > 1 && (
        <div>
          <label htmlFor={`${ids}-inst`} className="text-xs font-semibold">
            {t("cmp_institution")}
          </label>
          <select
            id={`${ids}-inst`}
            value={inst.institutionId}
            onChange={(e) => setInstId(e.target.value)}
            className="mt-1 block max-w-sm rounded-md border border-input bg-card px-3 py-2 text-sm"
          >
            {permissions.institutions.map((i) => (
              <option key={i.institutionId} value={i.institutionId}>
                {lang === "ar" ? i.nameAr : i.nameEn}
              </option>
            ))}
          </select>
        </div>
      )}
      {inst.actions["investor.list"] && <ProfilesSection inst={inst} key={`p-${inst.institutionId}`} />}
      {inst.actions["eligibility_rules.view"] && (
        <EligibilityRulesForm
          key={`r-${inst.institutionId}`}
          institutionId={inst.institutionId}
          canPublish={inst.actions["eligibility_rules.publish"]}
        />
      )}
      {inst.actions["conflict.view"] && <ConflictsSection inst={inst} key={`c-${inst.institutionId}`} />}
    </div>
  );
}

function ProfilesSection({ inst }: { inst: InstitutionPermissions }) {
  const { t } = useI18n();
  const ids = useId();
  const errorMessage = useErrorMessage();
  const listFn = useServerFn(listInvestorProfiles);
  const q = useQuery({
    queryKey: ["compliance-profiles", inst.institutionId],
    queryFn: () => listFn({ data: { institutionId: inst.institutionId } }),
    retry: false,
  });
  const [announcement, setAnnouncement] = useState("");

  return (
    <section aria-labelledby={`${ids}-title`} className="rounded-lg border border-border bg-card p-4">
      <h3 id={`${ids}-title`} className="text-sm font-semibold">
        {t("cmp_profilesTitle")}
      </h3>
      <p className="mt-1 text-xs text-muted-foreground">
        {t("cmp_kycVerifierNote")}
        <PlaceholderBadge />
      </p>
      {q.isLoading ? (
        <p className="mt-3 text-sm text-muted-foreground">{t("loading")}</p>
      ) : q.isError ? (
        <p role="alert" className="mt-3 text-sm text-muted-foreground">
          {errorCode(q.error) === PENDING_DB_UPDATE ? t("cmp_pendingDb") : errorMessage(q.error, ADMIN_ERROR_KEYS)}
        </p>
      ) : !q.data?.length ? (
        <p className="mt-3 text-sm text-muted-foreground">{t("cmp_noProfiles")}</p>
      ) : (
        <div className="mt-3 overflow-x-auto">
          <table className="w-full text-sm">
            <caption className="sr-only">{t("cmp_profilesTitle")}</caption>
            <thead>
              <tr className="text-start text-xs text-muted-foreground">
                <th scope="col" className="py-2 text-start font-medium">{t("cmp_colUser")}</th>
                <th scope="col" className="py-2 text-start font-medium">{t("cmp_colCategory")}</th>
                <th scope="col" className="py-2 text-start font-medium">{t("cmp_colKyc")}</th>
                <th scope="col" className="py-2 text-start font-medium">{t("cmp_colExpires")}</th>
                <th scope="col" className="py-2 text-start font-medium">{t("cmp_colActions")}</th>
              </tr>
            </thead>
            <tbody>
              {q.data.map((p) => (
                <ProfileRow key={p.userId} inst={inst} profile={p} onAnnounce={setAnnouncement} />
              ))}
            </tbody>
          </table>
        </div>
      )}
      <LiveRegion message={announcement} />
    </section>
  );
}

function ProfileRow({
  inst,
  profile,
  onAnnounce,
}: {
  inst: InstitutionPermissions;
  profile: InvestorProfileRow;
  onAnnounce: (m: string) => void;
}) {
  const { t, lang } = useI18n();
  const ids = useId();
  const qc = useQueryClient();
  const errorMessage = useErrorMessage();
  const kycFn = useServerFn(setInvestorKyc);
  const catFn = useServerFn(setInvestorCategory);
  const [open, setOpen] = useState(false);
  const [status, setStatus] = useState<KycStatus>(isKyc(profile.kycStatus) ? profile.kycStatus : "pending");
  const [expires, setExpires] = useState(profile.kycExpiresAt ? profile.kycExpiresAt.slice(0, 10) : "");
  const [note, setNote] = useState("");
  const [category, setCategory] = useState<string>(isCategory(profile.category) ? profile.category : "");

  const done = () => {
    onAnnounce(t("cmp_saved"));
    toast.success(t("cmp_saved"));
    void qc.invalidateQueries({ queryKey: ["compliance-profiles", inst.institutionId] });
  };
  const fail = (e: unknown) => {
    const msg = errorMessage(e, ADMIN_ERROR_KEYS);
    onAnnounce(msg);
    toast.error(msg);
  };

  const kyc = useMutation({
    mutationFn: () => {
      if (status === "verified" && !expires) throw new Error("KYC_EXPIRY_REQUIRED");
      return kycFn({
        data: {
          institutionId: inst.institutionId,
          userId: profile.userId,
          status,
          expiresAt: expires ? new Date(`${expires}T23:59:59Z`).toISOString() : null,
          note: note.trim() || null,
        },
      });
    },
    onSuccess: () => {
      setNote("");
      done();
    },
    onError: fail,
  });
  const cat = useMutation({
    mutationFn: () =>
      catFn({
        data: {
          institutionId: inst.institutionId,
          userId: profile.userId,
          category: isCategory(category) ? category : null,
        },
      }),
    onSuccess: done,
    onError: fail,
  });

  const canKyc = inst.actions["kyc.verify"];
  const canCat = inst.actions["investor.set_category"];
  const field = "rounded-md border border-input bg-card px-2 py-1.5 text-sm";

  return (
    <>
      <tr className="border-t border-border align-top">
        <td className="py-2 font-mono text-xs" dir="ltr" title={profile.userId}>
          {shortId(profile.userId)}
        </td>
        <td className="py-2">
          {isCategory(profile.category) ? t(CATEGORY_KEY[profile.category]) : t("cmp_cat_none")}
        </td>
        <td className="py-2">{isKyc(profile.kycStatus) ? t(KYC_KEY[profile.kycStatus]) : profile.kycStatus}</td>
        <td className="py-2">{profile.kycExpiresAt ? formatDay(profile.kycExpiresAt, lang) : "—"}</td>
        <td className="py-2">
          {(canKyc || canCat) && (
            <button
              type="button"
              aria-expanded={open}
              aria-controls={`${ids}-edit`}
              onClick={() => setOpen((v) => !v)}
              className="text-xs font-semibold underline"
            >
              {t("cmp_edit")}
            </button>
          )}
        </td>
      </tr>
      {open && (
        <tr id={`${ids}-edit`}>
          <td colSpan={5} className="pb-4">
            <div className="flex flex-wrap items-end gap-4 rounded-md bg-muted/40 p-3">
              {canKyc && (
                <form
                  className="flex flex-wrap items-end gap-2"
                  noValidate
                  onSubmit={(e) => {
                    e.preventDefault();
                    kyc.mutate();
                  }}
                >
                  <label className="text-xs">
                    <span className="block font-semibold">{t("cmp_kycStatus")}</span>
                    <select value={status} onChange={(e) => setStatus(e.target.value as KycStatus)} className={field}>
                      {KYC_STATUSES.map((s) => (
                        <option key={s} value={s}>
                          {t(KYC_KEY[s])}
                        </option>
                      ))}
                    </select>
                  </label>
                  <label className="text-xs">
                    <span className="block font-semibold">{t("cmp_expiresAt")}</span>
                    <input
                      type="date"
                      dir="ltr"
                      value={expires}
                      required={status === "verified"}
                      onChange={(e) => setExpires(e.target.value)}
                      className={field}
                    />
                  </label>
                  <label className="text-xs">
                    <span className="block font-semibold">{t("cmp_note")}</span>
                    <input
                      type="text"
                      value={note}
                      maxLength={KYC_NOTE_MAX}
                      onChange={(e) => setNote(e.target.value)}
                      className={field}
                    />
                    <span className="block text-[10px] text-muted-foreground">{t("cmp_noteHint")}</span>
                  </label>
                  <button
                    type="submit"
                    disabled={kyc.isPending}
                    className="min-h-9 rounded-md gold-gradient px-3 text-xs font-semibold text-ink disabled:opacity-50"
                  >
                    {kyc.isPending ? t("loading") : t("cmp_saveKyc")}
                  </button>
                </form>
              )}
              {canCat && (
                <form
                  className="flex flex-wrap items-end gap-2"
                  noValidate
                  onSubmit={(e) => {
                    e.preventDefault();
                    cat.mutate();
                  }}
                >
                  <label className="text-xs">
                    <span className="block font-semibold">{t("cmp_colCategory")}</span>
                    <select value={category} onChange={(e) => setCategory(e.target.value)} className={field}>
                      <option value="">{t("cmp_cat_none")}</option>
                      {INVESTOR_CATEGORIES.map((c) => (
                        <option key={c} value={c}>
                          {t(CATEGORY_KEY[c])}
                        </option>
                      ))}
                    </select>
                  </label>
                  <button
                    type="submit"
                    disabled={cat.isPending}
                    className="min-h-9 rounded-md border border-border px-3 text-xs font-semibold disabled:opacity-50"
                  >
                    {cat.isPending ? t("loading") : t("cmp_saveCategory")}
                  </button>
                </form>
              )}
            </div>
          </td>
        </tr>
      )}
    </>
  );
}

function ConflictsSection({ inst }: { inst: InstitutionPermissions }) {
  const { t, lang } = useI18n();
  const ids = useId();
  const errorMessage = useErrorMessage();
  const listFn = useServerFn(listConflictDeclarations);
  const q = useQuery({
    queryKey: ["compliance-conflicts", inst.institutionId],
    queryFn: () => listFn({ data: { institutionId: inst.institutionId } }),
    retry: false,
  });

  return (
    <section aria-labelledby={`${ids}-title`} className="rounded-lg border border-border bg-card p-4">
      <h3 id={`${ids}-title`} className="text-sm font-semibold">
        {t("cmp_conflictsTitle")}
      </h3>
      {q.isLoading ? (
        <p className="mt-3 text-sm text-muted-foreground">{t("loading")}</p>
      ) : q.isError ? (
        <p role="alert" className="mt-3 text-sm text-muted-foreground">
          {errorCode(q.error) === PENDING_DB_UPDATE ? t("cmp_pendingDb") : errorMessage(q.error, ADMIN_ERROR_KEYS)}
        </p>
      ) : !q.data?.length ? (
        <p className="mt-3 text-sm text-muted-foreground">{t("cmp_noConflicts")}</p>
      ) : (
        <div className="mt-3 overflow-x-auto">
          <table className="w-full text-sm">
            <caption className="sr-only">{t("cmp_conflictsTitle")}</caption>
            <thead>
              <tr className="text-xs text-muted-foreground">
                <th scope="col" className="py-2 text-start font-medium">{t("cmp_colUser")}</th>
                <th scope="col" className="py-2 text-start font-medium">{t("cmp_colRelationship")}</th>
                <th scope="col" className="py-2 text-start font-medium">{t("cmp_colCounterparty")}</th>
                <th scope="col" className="py-2 text-start font-medium">{t("cmp_colDeclaredAt")}</th>
                <th scope="col" className="py-2 text-start font-medium">{t("cmp_colState")}</th>
              </tr>
            </thead>
            <tbody>
              {q.data.map((c) => (
                <tr key={c.id} className="border-t border-border align-top">
                  <td className="py-2 font-mono text-xs" dir="ltr" title={c.userId}>
                    {shortId(c.userId)}
                  </td>
                  <td className="py-2">{c.relationship in RELATIONSHIP_KEY ? t(RELATIONSHIP_KEY[c.relationship as ConflictRelationship]) : c.relationship}</td>
                  <td className="py-2">{c.counterparty ?? (c.companyId ? shortId(c.companyId) : "—")}</td>
                  <td className="py-2">{formatDay(c.createdAt, lang)}</td>
                  <td className="py-2">{c.withdrawnAt ? t("cmp_withdrawn") : t("cmp_active")}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </section>
  );
}
