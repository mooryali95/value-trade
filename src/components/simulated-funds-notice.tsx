import { Info } from "@phosphor-icons/react";
import { useI18n } from "@/lib/i18n";

/**
 * Persistent "Simulated funds" disclosure for every surface that shows cash
 * or money values. Static copy (role="note", not a live region) so assistive
 * tech reads it once in document order; it never animates.
 */
export function SimulatedFundsNotice({ className = "" }: { className?: string }) {
  const { t } = useI18n();
  return (
    <div
      role="note"
      aria-label={t("sim_fundsLabel")}
      data-testid="simulated-funds-notice"
      className={`mb-4 flex items-start gap-2 rounded-lg border border-[var(--gold)]/35 bg-[var(--gold-soft)]/50 px-3 py-2 text-xs leading-relaxed text-ink ${className}`}
    >
      <Info size={16} weight="duotone" aria-hidden className="mt-0.5 shrink-0 text-[var(--gold-deep)]" />
      <p className="min-w-0 flex-1" dir="auto">
        <strong className="font-semibold">{t("sim_fundsLabel")}</strong>
        {" · "}
        {t("sim_fundsBody")}
      </p>
    </div>
  );
}
