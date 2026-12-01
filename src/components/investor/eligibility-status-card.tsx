import { useQuery } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { ShieldCheck } from "lucide-react";
import { useI18n, type Key } from "@/lib/i18n";
import { getMyEligibility } from "@/lib/eligibility/eligibility.functions";
import { isKnownReason } from "@/lib/eligibility/settings";
import { Num } from "@/components/num";

/**
 * Investor self-view of eligibility (Phase 3). Read-only: the result is NOT
 * enforced on trading yet (Phase 8). Figures are rendered statically (no motion).
 * Hidden gracefully when the database migration is not applied yet.
 */
export function EligibilityStatusCard() {
  const { t } = useI18n();
  const fn = useServerFn(getMyEligibility);
  const q = useQuery({ queryKey: ["my-eligibility"], queryFn: () => fn(), retry: false });

  const reasonLabel = (r: string): string =>
    isKnownReason(r) ? t(`inv_reason_${r}` as Key) : t("inv_reason_unknown");

  return (
    <section aria-labelledby="inv-elig-title" className="rounded-xl border border-border/70 bg-card p-5 shadow-card">
      <div className="mb-1 flex items-center gap-2">
        <ShieldCheck className="h-4 w-4 text-[var(--gold-deep)]" aria-hidden />
        <h2 id="inv-elig-title" className="text-[15px] font-bold text-ink">{t("inv_eligTitle")}</h2>
      </div>
      <p className="mb-3 text-xs text-muted-foreground">{t("inv_eligNotEnforced")}</p>
      <div role="status" aria-live="polite" aria-atomic="true">
        {q.isLoading ? null : q.isError ? (
          <p className="text-sm text-muted-foreground">{t("inv_eligLoadError")}</p>
        ) : q.data?.pendingDbUpdate ? (
          <p className="text-sm text-muted-foreground">{t("inv_eligPendingDb")}</p>
        ) : !q.data || q.data.entries.length === 0 ? (
          <p className="text-sm text-muted-foreground">{t("inv_eligNone")}</p>
        ) : (
          <ul className="space-y-3">
            {q.data.entries.map(({ institutionId, result }) => (
              <li key={institutionId} className="rounded-lg border border-border/50 p-3">
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <span className="text-xs text-muted-foreground">
                    {t("inv_eligInstitution")}: <span dir="ltr" className="font-mono">{institutionId.slice(0, 8)}</span>
                  </span>
                  <span className={`rounded-full border px-2 py-0.5 text-[11px] font-semibold ${result.eligible ? "border-emerald-600/40 text-emerald-700 dark:text-emerald-400" : "border-border text-muted-foreground"}`}>
                    {result.eligible ? t("inv_eligEligible") : t("inv_eligNotEligible")}
                  </span>
                </div>
                {result.reasons.length > 0 && (
                  <ul className="mt-2 list-disc space-y-0.5 ps-5 text-[13px] text-ink">
                    {result.reasons.map((r) => <li key={r}>{reasonLabel(r)}</li>)}
                  </ul>
                )}
                {result.rule_version != null && (
                  <dl className="mt-2 grid grid-cols-1 gap-1 text-xs text-muted-foreground sm:grid-cols-2">
                    <div><dt className="inline">{t("inv_eligRuleVersion")}: </dt><dd className="inline"><Num value={result.rule_version} kind="qty" /></dd></div>
                    <CapRow label={t("inv_eligCapAnnual")} value={result.caps?.per_investor_annual_cap} none={t("inv_eligNoCap")} kind="currency" />
                    <CapRow label={t("inv_eligCapOffering")} value={result.caps?.per_offering_cap} none={t("inv_eligNoCap")} kind="currency" />
                    <CapRow label={t("inv_eligCapPct")} value={result.caps?.per_offering_cap_pct} none={t("inv_eligNoCap")} kind="number" />
                  </dl>
                )}
              </li>
            ))}
          </ul>
        )}
      </div>
    </section>
  );
}

function CapRow({ label, value, none, kind }: { label: string; value: number | null | undefined; none: string; kind: "currency" | "number" }) {
  return (
    <div>
      <dt className="inline">{label}: </dt>
      <dd className="inline">{value == null ? none : <Num value={value} kind={kind} />}</dd>
    </div>
  );
}
