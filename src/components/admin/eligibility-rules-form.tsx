import { useServerFn } from "@tanstack/react-start";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useEffect, useId, useState } from "react";
import { toast } from "sonner";
import { LiveRegion } from "@/components/live-region";
import { useI18n, type Key } from "@/lib/i18n";
import { errorCode, useErrorMessage } from "@/hooks/use-error-message";
import { PENDING_DB_UPDATE } from "@/lib/db/missing-object";
import {
  getEligibilityRules,
  publishEligibilityRule,
  type EligibilityRuleRow,
} from "@/lib/admin/compliance.functions";
import {
  DEFAULT_KYC_VERIFIER,
  INVESTOR_CATEGORIES,
  KYC_VERIFIERS,
  eligibilityRuleInputSchema,
  type InvestorCategory,
  type KycVerifier,
} from "@/lib/eligibility/settings";

/**
 * Versioned, per-institution eligibility rules (Phase 3). Every default is a
 * placeholder pending an owner decision; publishing inserts a new version
 * (rules are insert-only in the database). Eligibility is not yet enforced
 * on trading (Phase 8 subscriptions will enforce it).
 */

export const CATEGORY_KEY: Record<InvestorCategory, Key> = {
  staff: "cmp_cat_staff",
  faculty: "cmp_cat_faculty",
  student: "cmp_cat_student",
  alumni: "cmp_cat_alumni",
  affiliate: "cmp_cat_affiliate",
  other: "cmp_cat_other",
};

const VERIFIER_KEY: Record<KycVerifier, Key> = {
  manual_compliance: "cmp_verifier_manual_compliance",
  hr: "cmp_verifier_hr",
  provider: "cmp_verifier_provider",
};

export const ADMIN_ERROR_KEYS: Partial<Record<string, Key>> = {
  FORBIDDEN: "cmp_forbidden",
  SELF_ACTION_FORBIDDEN: "cmp_selfForbidden",
  TARGET_NOT_FOUND: "cmp_targetNotFound",
  KYC_EXPIRY_REQUIRED: "cmp_expiryRequired",
  INVALID_INPUT: "cmp_invalidInput",
  INVALID_CATEGORY: "cmp_invalidInput",
  INVALID_KYC_STATUS: "cmp_invalidInput",
  NOTE_TOO_LONG: "cmp_invalidInput",
  [PENDING_DB_UPDATE]: "cmp_pendingDb",
};

function capToInput(v: number | null): string {
  return v === null ? "" : String(v);
}
function inputToCap(v: string): number | null {
  const s = v.trim();
  return s === "" ? null : Number(s);
}

export function PlaceholderBadge() {
  const { t } = useI18n();
  return (
    <span className="ms-2 inline-block rounded border border-dashed border-[var(--gold-deep)] px-1.5 py-0.5 text-[10px] font-medium text-muted-foreground">
      {t("cmp_placeholder")}
    </span>
  );
}

export function EligibilityRulesForm({
  institutionId,
  canPublish,
}: {
  institutionId: string;
  canPublish: boolean;
}) {
  const { t } = useI18n();
  const ids = useId();
  const qc = useQueryClient();
  const errorMessage = useErrorMessage();
  const getFn = useServerFn(getEligibilityRules);
  const publishFn = useServerFn(publishEligibilityRule);
  const [announcement, setAnnouncement] = useState("");

  const rules = useQuery({
    queryKey: ["compliance-rules", institutionId],
    queryFn: () => getFn({ data: { institutionId } }),
    retry: false,
  });
  const current: EligibilityRuleRow | undefined = (rules.data ?? []).reduce<EligibilityRuleRow | undefined>(
    (best, r) => (!best || r.version > best.version ? r : best),
    undefined,
  );

  const [cats, setCats] = useState<InvestorCategory[]>([...INVESTOR_CATEGORIES]);
  const [verifier, setVerifier] = useState<KycVerifier>(DEFAULT_KYC_VERIFIER);
  const [annual, setAnnual] = useState("");
  const [offering, setOffering] = useState("");
  const [pct, setPct] = useState("");
  const [touched, setTouched] = useState(false);

  useEffect(() => {
    if (!current) return;
    setCats(current.allowedCategories.filter((c): c is InvestorCategory =>
      (INVESTOR_CATEGORIES as readonly string[]).includes(c),
    ));
    setVerifier(
      (KYC_VERIFIERS as readonly string[]).includes(current.kycVerifier)
        ? (current.kycVerifier as KycVerifier)
        : DEFAULT_KYC_VERIFIER,
    );
    setAnnual(capToInput(current.perInvestorAnnualCap));
    setOffering(capToInput(current.perOfferingCap));
    setPct(capToInput(current.perOfferingCapPct));
  }, [current?.id]); // eslint-disable-line react-hooks/exhaustive-deps

  const parsed = eligibilityRuleInputSchema.safeParse({
    allowedCategories: cats,
    minKycStatus: "verified",
    kycVerifier: verifier,
    perInvestorAnnualCap: inputToCap(annual),
    perOfferingCap: inputToCap(offering),
    perOfferingCapPct: inputToCap(pct),
  });

  const publish = useMutation({
    mutationFn: () => {
      if (!parsed.success) throw new Error("INVALID_INPUT");
      return publishFn({ data: { ...parsed.data, institutionId } });
    },
    onSuccess: () => {
      setAnnouncement(t("cmp_published"));
      toast.success(t("cmp_published"));
      setTouched(false);
      void qc.invalidateQueries({ queryKey: ["compliance-rules", institutionId] });
    },
    onError: (e) => {
      const msg = errorMessage(e, ADMIN_ERROR_KEYS);
      setAnnouncement(msg);
      toast.error(msg);
    },
  });

  if (rules.isLoading) return <p className="text-sm text-muted-foreground">{t("loading")}</p>;
  if (rules.isError) {
    return (
      <p className="text-sm text-muted-foreground">
        {errorCode(rules.error) === PENDING_DB_UPDATE ? t("cmp_pendingDb") : errorMessage(rules.error, ADMIN_ERROR_KEYS)}
      </p>
    );
  }

  const disabled = !canPublish || publish.isPending;
  const inputCls =
    "w-full rounded-md border border-input bg-card px-3 py-2 text-sm outline-none focus:border-[var(--gold-deep)] disabled:opacity-60";

  return (
    <section aria-labelledby={`${ids}-title`} className="rounded-lg border border-border bg-card p-4">
      <h3 id={`${ids}-title`} className="text-sm font-semibold">
        {t("cmp_rulesTitle")}
      </h3>
      <p className="mt-1 text-xs text-muted-foreground">{t("cmp_rulesDesc")}</p>
      <p className="mt-1 text-xs text-muted-foreground">{t("cmp_notEnforced")}</p>
      <p className="mt-2 text-xs font-medium">
        {current ? `${t("cmp_currentVersion")}: v${current.version}` : t("cmp_noRules")}
      </p>
      {!canPublish && <p className="mt-1 text-xs text-muted-foreground">{t("cmp_rulesReadOnly")}</p>}

      <form
        className="mt-4 space-y-4"
        noValidate
        onSubmit={(e) => {
          e.preventDefault();
          setTouched(true);
          if (parsed.success && canPublish) publish.mutate();
        }}
      >
        <fieldset disabled={disabled}>
          <legend className="text-xs font-semibold">
            {t("cmp_allowedCategories")}
            <PlaceholderBadge />
          </legend>
          <div className="mt-2 flex flex-wrap gap-3">
            {INVESTOR_CATEGORIES.map((c) => (
              <label key={c} className="flex items-center gap-1.5 text-sm">
                <input
                  type="checkbox"
                  checked={cats.includes(c)}
                  onChange={(e) =>
                    setCats((prev) => (e.target.checked ? [...prev, c] : prev.filter((x) => x !== c)))
                  }
                />
                {t(CATEGORY_KEY[c])}
              </label>
            ))}
          </div>
        </fieldset>

        <div>
          <p className="text-xs font-semibold">
            {t("cmp_minKyc")}: {t("cmp_kyc_verified")}
            <PlaceholderBadge />
          </p>
        </div>

        <div>
          <label htmlFor={`${ids}-verifier`} className="text-xs font-semibold">
            {t("cmp_kycVerifier")}
            <PlaceholderBadge />
          </label>
          <select
            id={`${ids}-verifier`}
            value={verifier}
            disabled={disabled}
            onChange={(e) => setVerifier(e.target.value as KycVerifier)}
            className={`mt-1 max-w-xs ${inputCls}`}
          >
            {KYC_VERIFIERS.map((v) => (
              <option key={v} value={v}>
                {t(VERIFIER_KEY[v])}
              </option>
            ))}
          </select>
        </div>

        <div className="grid gap-3 sm:grid-cols-3">
          {(
            [
              ["annual", "cmp_capAnnual", annual, setAnnual],
              ["offering", "cmp_capOffering", offering, setOffering],
              ["pct", "cmp_capPct", pct, setPct],
            ] as const
          ).map(([id, label, value, set]) => (
            <div key={id}>
              <label htmlFor={`${ids}-${id}`} className="text-xs font-semibold">
                {t(label)}
                <PlaceholderBadge />
              </label>
              <input
                id={`${ids}-${id}`}
                type="number"
                inputMode="decimal"
                dir="ltr"
                min={0}
                max={id === "pct" ? 100 : undefined}
                step="any"
                value={value}
                disabled={disabled}
                placeholder={t("cmp_capUnset")}
                onChange={(e) => set(e.target.value)}
                className={`mt-1 ${inputCls}`}
              />
            </div>
          ))}
        </div>
        <p className="text-xs text-muted-foreground">{t("cmp_lowestCap")}</p>

        {touched && !parsed.success && (
          <p role="alert" className="text-xs text-[var(--bear)]">
            {t("cmp_invalidRule")}
          </p>
        )}

        {canPublish && (
          <button
            type="submit"
            disabled={disabled}
            className="min-h-10 rounded-md gold-gradient px-4 text-sm font-semibold text-ink disabled:opacity-50"
          >
            {publish.isPending ? t("loading") : t("cmp_publish")}
          </button>
        )}
      </form>
      <LiveRegion message={announcement} />
    </section>
  );
}
