import { useState } from "react";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useServerFn } from "@tanstack/react-start";
import { toast } from "sonner";
import { useI18n, type Key } from "@/lib/i18n";
import { useErrorMessage } from "@/hooks/use-error-message";
import {
  CONFLICT_RELATIONSHIPS,
  declareConflict,
  getMyEligibility,
  listMyConflicts,
  withdrawConflict,
  type ConflictRelationship,
} from "@/lib/eligibility/eligibility.functions";
import { CONFLICT_DETAILS_MAX } from "@/lib/eligibility/settings";

/**
 * Self-declared conflicts of interest (Phase 3). The RPCs force the caller's
 * own user id in the database. No identity documents are collected here, and
 * nothing is sent to the investor assistant. Hidden when the migration is missing.
 */
export function ConflictDeclarationForm() {
  const { t } = useI18n();
  const errorMessage = useErrorMessage();
  const qc = useQueryClient();
  const eligFn = useServerFn(getMyEligibility);
  const listFn = useServerFn(listMyConflicts);
  const declareFn = useServerFn(declareConflict);
  const withdrawFn = useServerFn(withdrawConflict);

  const elig = useQuery({ queryKey: ["my-eligibility"], queryFn: () => eligFn(), retry: false });
  const list = useQuery({ queryKey: ["my-conflicts"], queryFn: () => listFn(), retry: false });

  const institutions = elig.data?.entries.filter((e) => e.result.code !== "NOT_MEMBER").map((e) => e.institutionId) ?? [];
  const [inst, setInst] = useState("");
  const [counterparty, setCounterparty] = useState("");
  const [relationship, setRelationship] = useState<ConflictRelationship>("employee");
  const [details, setDetails] = useState("");
  const [status, setStatus] = useState("");
  const institutionId = inst || institutions[0] || "";

  const declare = useMutation({
    mutationFn: () =>
      declareFn({
        data: {
          institutionId,
          companyId: null,
          counterparty: counterparty.trim(),
          relationship,
          details: details.trim() || null,
        },
      }),
    onSuccess: () => {
      setCounterparty("");
      setDetails("");
      setStatus(t("inv_cfSubmitted"));
      toast.success(t("inv_cfSubmitted"));
      qc.invalidateQueries({ queryKey: ["my-conflicts"] });
    },
    onError: (e) => toast.error(errorMessage(e)),
  });
  const withdraw = useMutation({
    mutationFn: (id: string) => withdrawFn({ data: { id } }),
    onSuccess: () => {
      setStatus(t("inv_cfWithdrawn"));
      toast.success(t("inv_cfWithdrawn"));
      qc.invalidateQueries({ queryKey: ["my-conflicts"] });
    },
    onError: (e) => toast.error(errorMessage(e)),
  });

  if (elig.data?.pendingDbUpdate || list.data?.pendingDbUpdate) return null;
  if (!elig.data || institutions.length === 0) return null;

  const canSubmit = !!institutionId && counterparty.trim().length > 0 && !declare.isPending;

  return (
    <section aria-labelledby="inv-cf-title" className="rounded-xl border border-border/70 bg-card p-5 shadow-card">
      <h2 id="inv-cf-title" className="mb-1 text-[15px] font-bold text-ink">{t("inv_cfTitle")}</h2>
      <p className="mb-3 text-xs text-muted-foreground">{t("inv_cfDesc")}</p>
      <form
        className="grid gap-3"
        onSubmit={(e) => {
          e.preventDefault();
          if (!counterparty.trim()) { setStatus(t("inv_cfCounterpartyRequired")); return; }
          if (canSubmit) declare.mutate();
        }}
      >
        {institutions.length > 1 && (
          <label className="grid gap-1 text-xs font-medium text-muted-foreground">
            {t("inv_cfInstitution")}
            <select value={institutionId} onChange={(e) => setInst(e.target.value)} className="min-h-10 rounded-md border border-input bg-background px-2 text-sm text-ink">
              {institutions.map((id) => <option key={id} value={id}>{id.slice(0, 8)}</option>)}
            </select>
          </label>
        )}
        <label className="grid gap-1 text-xs font-medium text-muted-foreground">
          {t("inv_cfCounterparty")}
          <input
            value={counterparty}
            onChange={(e) => setCounterparty(e.target.value)}
            maxLength={200}
            required
            className="min-h-10 rounded-md border border-input bg-background px-3 text-sm text-ink"
          />
        </label>
        <label className="grid gap-1 text-xs font-medium text-muted-foreground">
          {t("inv_cfRelationship")}
          <select value={relationship} onChange={(e) => setRelationship(e.target.value as ConflictRelationship)} className="min-h-10 rounded-md border border-input bg-background px-2 text-sm text-ink">
            {CONFLICT_RELATIONSHIPS.map((r) => <option key={r} value={r}>{t(`inv_rel_${r}` as Key)}</option>)}
          </select>
        </label>
        <label className="grid gap-1 text-xs font-medium text-muted-foreground">
          {t("inv_cfDetails")}
          <textarea
            value={details}
            onChange={(e) => setDetails(e.target.value)}
            maxLength={CONFLICT_DETAILS_MAX}
            rows={3}
            className="rounded-md border border-input bg-background px-3 py-2 text-sm text-ink"
          />
        </label>
        <button
          type="submit"
          disabled={!canSubmit}
          className="inline-flex min-h-10 items-center justify-center rounded-md gold-gradient px-4 text-sm font-semibold text-ink disabled:opacity-50"
        >
          {t("inv_cfSubmit")}
        </button>
      </form>
      <p role="status" aria-live="polite" aria-atomic="true" className="sr-only">{status}</p>

      <h3 className="mb-2 mt-5 text-[13px] font-bold text-ink">{t("inv_cfMine")}</h3>
      {list.data && list.data.conflicts.length === 0 ? (
        <p className="text-sm text-muted-foreground">{t("inv_cfNone")}</p>
      ) : (
        <ul className="space-y-2">
          {(list.data?.conflicts ?? []).map((c) => (
            <li key={c.id} className="flex flex-wrap items-center justify-between gap-2 rounded-lg border border-border/50 p-3 text-sm">
              <div className="min-w-0">
                <div className="truncate font-medium text-ink">{c.counterparty ?? "—"}</div>
                <div className="text-xs text-muted-foreground">
                  {(CONFLICT_RELATIONSHIPS as readonly string[]).includes(c.relationship) ? t(`inv_rel_${c.relationship}` as Key) : c.relationship}
                  {" · "}
                  {c.withdrawnAt ? t("inv_cfStatusWithdrawn") : t("inv_cfStatusActive")}
                </div>
              </div>
              {!c.withdrawnAt && (
                <button
                  type="button"
                  onClick={() => withdraw.mutate(c.id)}
                  disabled={withdraw.isPending}
                  className="min-h-9 rounded-md border border-border px-3 text-xs font-medium text-ink disabled:opacity-50"
                >
                  {t("inv_cfWithdraw")}
                </button>
              )}
            </li>
          ))}
        </ul>
      )}
    </section>
  );
}
