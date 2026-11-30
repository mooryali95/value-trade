import { useServerFn } from "@tanstack/react-start";
import { useQuery } from "@tanstack/react-query";
import { useState } from "react";
import { useI18n } from "@/lib/i18n";
import { useErrorMessage } from "@/hooks/use-error-message";
import { LuxurySkeleton } from "@/components/luxury-skeleton";
import { getInstitutionAdmin } from "@/lib/admin/institution.functions";
import { InstitutionList } from "@/components/admin/institution-settings";

/**
 * Institution names + Shariah settings as the "institution" tab of
 * /admin/ops (?tab=institution), so no new route file is needed. Visible to
 * platform_admin and institution admins; the server functions re-check this
 * and every change is audited by the service-role RPCs. Before the
 * migrations are applied the tab shows a "pending database update" notice and
 * the form stays read-only.
 */
export function InstitutionPanel() {
  const { t } = useI18n();
  const errorMessage = useErrorMessage();
  const getFn = useServerFn(getInstitutionAdmin);
  const q = useQuery({ queryKey: ["institution-admin"], queryFn: () => getFn(), retry: false });
  const [savePending, setSavePending] = useState(false);

  return (
    <section aria-labelledby="inst-panel-title" className="space-y-4">
      <div>
        <h2 id="inst-panel-title" className="text-xl font-bold text-ink">{t("inst_title")}</h2>
        <p className="mt-1 max-w-2xl text-sm text-ink-soft">{t("inst_intro")}</p>
      </div>
      {q.isLoading ? (
        <LuxurySkeleton lines={6} />
      ) : q.isError ? (
        <p role="alert" className="text-sm text-state-rejected">{errorMessage(q.error)}</p>
      ) : !q.data?.canAdmin ? (
        <p role="note" className="rounded-lg border border-border/60 bg-card p-4 text-sm text-ink-soft">
          {t("inst_accessDenied")}
        </p>
      ) : (
        <InstitutionList
          institutions={q.data.institutions}
          pending={q.data.pendingDbUpdate || savePending}
          onPendingDb={() => setSavePending(true)}
        />
      )}
    </section>
  );
}
