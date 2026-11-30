import { createFileRoute, useNavigate } from "@tanstack/react-router";
import { useServerFn } from "@tanstack/react-start";
import { useMutation, useQuery } from "@tanstack/react-query";
import { useState } from "react";
import { z } from "zod";
import { AppShell } from "@/components/app-shell";
import { PageHeader } from "@/components/page-header";
import { ErrorState } from "@/components/error-state";
import { EmptyState } from "@/components/empty-state";
import { LuxurySkeleton } from "@/components/luxury-skeleton";
import { AccessDenied } from "@/components/access-denied";
import { useI18n, type Key } from "@/lib/i18n";
import { useErrorMessage } from "@/hooks/use-error-message";
import { useActiveCompany } from "@/hooks/use-active-company";
import { useMyRoles } from "@/hooks/use-my-roles";
import { listMyCompanies } from "@/lib/tenants/company.functions";
import { submitProduct } from "@/lib/submissions/submissions.functions";
import { LifecycleSteps } from "@/lib/submissions/lifecycle";
import { SECTORS, sectorLabel } from "@/components/market-data";
import { toast } from "sonner";
import { ASSET_CLASSES, ASSET_CLASS_LABEL, type AssetClass } from "@/lib/market/asset-classes";
import { offeringFields } from "@/lib/submissions/offering-schema";
import { SubmissionDocuments } from "@/components/submission-documents";
import { Button } from "@/components/ui/button";
import { Switch } from "@/components/ui/switch";
import { getCompanyShariahSettings } from "@/lib/shariah/settings.functions";
import { effectiveShariahRequired, shariahReviewToggleVisible, shariahUiVisible } from "@/lib/shariah/settings";

const ASSET_LABEL: Record<AssetClass, Key> = ASSET_CLASS_LABEL;

export const Route = createFileRoute("/_authenticated/company/submit")({
  validateSearch: (s: Record<string, unknown>) =>
    z.object({ companyId: z.string().uuid().optional() }).parse(s),
  head: () => ({
    meta: [
      { property: "og:title", content: "تقديم طلب إدراج — وحدة القيمة | Submit for listing — Value Unit" },
      { property: "og:description", content: "قدّم منتج شركتك للمراجعة الشرعية ثم الإدراج في السوق." },
      { title: "تقديم طلب إدراج — وحدة القيمة | Submit for listing — Value Unit" },
      { name: "description", content: "قدّم منتج شركتك للمراجعة الشرعية ثم الإدراج في السوق." },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary" },
      { name: "robots", content: "noindex" },
    ],
  }),
  errorComponent: ({ reset }) => (<AppShell><div className="py-16"><ErrorState reset={reset} /></div></AppShell>),
  component: SubmitPage,
});

function SubmitPage() {
  const { t, lang } = useI18n();
  const errorMessage = useErrorMessage();
  const { companyId } = Route.useSearch();
  const navigate = useNavigate();
  const listFn = useServerFn(listMyCompanies);
  const submitFn = useServerFn(submitProduct);
  const list = useQuery({ queryKey: ["my-companies"], queryFn: () => listFn() });
  const { activeId } = useActiveCompany();
  const { companyRole, isLoading: rolesLoading } = useMyRoles();

  const [step, setStep] = useState(1);
  const [created, setCreated] = useState<string | null>(null);
  const [details, setDetails] = useState<Record<string, string>>({});
  const [form, setForm] = useState({
    companyId: companyId ?? activeId ?? "",
    asset_class: "brand" as AssetClass,
    symbol: "",
    name_ar: "",
    name_en: "",
    sector: "",
    prospectus_url: "",
  });
  const settingsFn = useServerFn(getCompanyShariahSettings);
  const shariahQ = useQuery({
    queryKey: ["company-shariah-settings", form.companyId],
    queryFn: () => settingsFn({ data: { companyId: form.companyId } }),
    enabled: Boolean(form.companyId),
    staleTime: 60_000,
  });
  // Until the settings load (or if they cannot be read) the wizard behaves as mandatory.
  const shariahMode = shariahQ.data?.mode ?? "mandatory";
  const [requestReview, setRequestReview] = useState<boolean | undefined>(undefined);
  const showReviewToggle = shariahReviewToggleVisible(shariahMode);
  const reviewRequested = effectiveShariahRequired(shariahMode, requestReview, shariahQ.data?.defaultRequired ?? true);
  const fields = offeringFields(form.asset_class);
  const detailsOk = form.asset_class === "brand" || fields.every((f) => !f.required || (details[f.key] ?? "").trim());

  const mutation = useMutation({
    mutationFn: () => submitFn({
      data: {
        companyId: form.companyId,
        asset_class: form.asset_class,
        symbol: form.symbol.toUpperCase(),
        name_ar: form.name_ar,
        name_en: form.name_en,
        sector: form.sector || undefined,
        prospectus_url: form.prospectus_url || undefined,
        offering_details: Object.fromEntries(Object.entries(details).filter(([k, v]) => v.trim() && fields.some((f) => f.key === k))),
        ...(showReviewToggle ? { shariahReviewRequested: reviewRequested } : {}),
      },
    }),
    onSuccess: (row) => {
      toast.success(t("submissionSubmitted"));
      setCreated(row.id);
    },
    onError: (e: unknown) => toast.error(errorMessage(e)),
  });
  const goToList = () =>
    navigate({ to: "/company/submissions", search: { companyId: form.companyId, q: "", status: "all", asset: "all", sortBy: "submitted", sortDir: "desc", page: 1, pageSize: 25 } });

  const targetCompanyId = form.companyId || companyId || activeId || "";
  const role = targetCompanyId ? companyRole(targetCompanyId) : undefined;
  const canSubmit = role === "owner" || role === "finance";

  if (!rolesLoading && targetCompanyId && !canSubmit) {
    return (
      <AppShell>
        <div className="py-16"><AccessDenied /></div>
      </AppShell>
    );
  }

  const stepTitles = [t("wizardStepCompany"), t("wizardStepDetails"), t("wizardReview")];
  const step1Ok = Boolean(form.companyId);
  const step2Ok = Boolean(form.symbol && form.name_ar && form.name_en && detailsOk);

  if (created) {
    return (
      <AppShell>
        <PageHeader eyebrow={t("companies")} title={t("submitProductForm")} />
        <div className="mx-auto max-w-2xl space-y-4 rounded-xl border border-border/60 bg-card p-6">
          <p className="text-sm text-ink">
            {lang === "ar"
              ? "تم استلام طلب الطرح. أرفق الآن نشرة الإصدار والمستندات الداعمة (PDF أو صور) ليراجعها المختصون."
              : "Offering received. Attach the prospectus and supporting documents (PDF or images) for review."}
          </p>
          <SubmissionDocuments submissionId={created} canUpload canDelete />
          <Button type="button" onClick={goToList} className="min-h-11 w-full rounded-md gold-gradient px-4 text-sm font-semibold text-ink">
            {lang === "ar" ? "الانتقال إلى طلباتي" : "Go to my submissions"}
          </Button>
        </div>
      </AppShell>
    );
  }
  const companyName = (list.data ?? []).find((m) => m.company.id === form.companyId)?.company;

  return (
    <AppShell>
      <PageHeader
        eyebrow={t("companies")}
        title={t("submitProductForm")}
        crumbs={[{ label: t("companies"), to: "/company/settings" }, { label: t("submitProductForm") }]}
      />

      <LifecycleSteps compact />

      {list.isLoading ? (
        <LuxurySkeleton lines={4} />
      ) : list.isError ? (
        <div className="py-8"><ErrorState reset={() => list.refetch()} /></div>
      ) : (list.data ?? []).length === 0 ? (
        <EmptyState title={t("g_noCompaniesTitle")} description={t("g_noCompaniesDesc")} />
      ) : (
        <div className="mx-auto max-w-2xl space-y-3 rounded-xl border border-border/60 bg-card p-6">
          <ol className="mb-2 grid grid-cols-3 gap-2">
            {stepTitles.map((label, i) => {
              const n = i + 1;
              const state = n === step ? "current" : n < step ? "done" : "todo";
              return (
                <li key={label} aria-current={n === step ? "step" : undefined} className="min-w-0">
                  <div
                    className={`h-1 rounded-full ${
                      state === "todo" ? "bg-border" : "bg-[var(--gold-deep)]"
                    }`}
                  />
                  <div className={`mt-1.5 truncate text-label ${state === "current" ? "text-ink" : "text-ink-soft"}`}>
                    {t("wizardStep")} {n} {t("wizardOf")} {stepTitles.length}
                  </div>
                  <div className={`break-words text-caption ${state === "current" ? "font-semibold text-ink" : "text-ink-soft"}`}>
                    {label}
                  </div>
                </li>
              );
            })}
          </ol>

          {step === 1 && (
          <>
          <Field label={t("company")} required>
            <select value={form.companyId} onChange={(e) => setForm({ ...form, companyId: e.target.value })} className="w-full rounded-md border border-border bg-background px-3 py-2 text-sm">
              <option value="">{t("g_selectCompany")}</option>
              {(list.data ?? []).map((m) => (
                <option key={m.company.id} value={m.company.id}>{lang === "ar" ? m.company.name_ar : m.company.name_en}</option>
              ))}
            </select>
          </Field>
          <Field label={t("g_colClass")}>
            <select value={form.asset_class} onChange={(e) => { setForm({ ...form, asset_class: e.target.value as AssetClass }); setDetails({}); }} className="w-full rounded-md border border-border bg-background px-3 py-2 text-sm">
              {ASSET_CLASSES.map((c) => (
                <option key={c} value={c}>{t(ASSET_CLASS_LABEL[c])}</option>
              ))}
            </select>
          </Field>
          {showReviewToggle && (
            <div className="flex items-start justify-between gap-3 rounded-lg border border-border/60 p-3">
              <div className="min-w-0">
                <label htmlFor="request-shariah-review" className="text-sm font-semibold text-ink">
                  {t("sh_requestReview")}
                </label>
                <p id="request-shariah-review-hint" className="mt-1 text-caption text-ink-soft">
                  {t("sh_requestReviewHint")}
                </p>
              </div>
              <Switch
                id="request-shariah-review"
                aria-describedby="request-shariah-review-hint"
                checked={reviewRequested}
                onCheckedChange={(v) => setRequestReview(Boolean(v))}
              />
            </div>
          )}
          {!shariahUiVisible(shariahMode) && (
            <p className="rounded-lg border border-dashed border-border p-3 text-caption text-ink-soft">
              {t("sh_notScreenedSubmitNote")}
            </p>
          )}
          {shariahQ.data?.pendingDbUpdate && (
            <p role="note" className="rounded-lg border border-border/60 bg-secondary/20 p-3 text-caption text-ink-soft">
              {t("inst_pendingDbUpdate")}
            </p>
          )}
          </>
          )}

          {step === 2 && (
          <>
          <Field label={t("ux_offeringSymbol")} required>
            <input dir="ltr" value={form.symbol} onChange={(e) => setForm({ ...form, symbol: e.target.value })} className="w-full rounded-md border border-border bg-background px-3 py-2 text-sm" />
          </Field>
          <div className="grid grid-cols-2 gap-3">
            <Field label={t("nameAr")} required>
              <input dir="rtl" value={form.name_ar} onChange={(e) => setForm({ ...form, name_ar: e.target.value })} className="w-full rounded-md border border-border bg-background px-3 py-2 text-sm" />
            </Field>
            <Field label={t("nameEn")} required>
              <input dir="ltr" value={form.name_en} onChange={(e) => setForm({ ...form, name_en: e.target.value })} className="w-full rounded-md border border-border bg-background px-3 py-2 text-sm" />
            </Field>
          </div>
          <Field label={t("sector")}>
            <select value={form.sector} onChange={(e) => setForm({ ...form, sector: e.target.value })} className="w-full rounded-md border border-border bg-background px-3 py-2 text-sm">
              <option value="">—</option>
              {SECTORS.map((s) => (
                <option key={s} value={s}>{sectorLabel(s, t)}</option>
              ))}
            </select>
          </Field>
          <Field label={t("prospectusUrl")}>
            <input type="url" value={form.prospectus_url} onChange={(e) => setForm({ ...form, prospectus_url: e.target.value })} className="w-full rounded-md border border-border bg-background px-3 py-2 text-sm" placeholder="https://..." />
          </Field>
          {fields.length > 0 && (
            <fieldset className="space-y-3 rounded-lg border border-border/60 p-3">
              <legend className="px-1 text-caption font-semibold text-ink">
                {lang === "ar" ? "بيانات نشرة الإصدار" : "Prospectus details"}
              </legend>
              {fields.map((f) => {
                const label = `${lang === "ar" ? f.ar : f.en}${f.required && form.asset_class !== "brand" ? " *" : ""}`;
                const cls = "w-full rounded-md border border-border bg-background px-3 py-2 text-sm";
                const v = details[f.key] ?? "";
                const set = (x: string) => setDetails({ ...details, [f.key]: x });
                return (
                  <Field key={f.key} label={label}>
                    {f.kind === "longtext" ? (
                      <textarea rows={3} maxLength={2000} value={v} onChange={(e) => set(e.target.value)} className={cls} />
                    ) : (
                      <input type={f.kind === "number" ? "number" : f.kind === "date" ? "date" : "text"} min={f.kind === "number" ? 0 : undefined} step="any" value={v} onChange={(e) => set(e.target.value)} className={cls} />
                    )}
                  </Field>
                );
              })}
            </fieldset>
          )}
          </>
          )}

          {step === 3 && (
            <div className="space-y-3">
              <dl className="divide-y divide-border/40 rounded-lg border border-border/60 bg-secondary/20 text-caption">
                <Row label={t("company")} value={companyName ? (lang === "ar" ? companyName.name_ar : companyName.name_en) : "—"} />
                <Row label={t("g_colClass")} value={t(ASSET_LABEL[form.asset_class])} />
                <Row label={t("ux_offeringSymbol")} value={form.symbol.toUpperCase() || "—"} />
                <Row label={t("nameAr")} value={form.name_ar || "—"} />
                <Row label={t("nameEn")} value={form.name_en || "—"} />
                <Row label={t("sector")} value={sectorLabel(form.sector, t) || "—"} />
                <Row label={t("prospectusUrl")} value={form.prospectus_url || "—"} />
                <Row
                  label={t("shariah")}
                  value={!shariahUiVisible(shariahMode) || !reviewRequested ? t("sh_notScreened") : t("sh_reviewRequested")}
                />
                {fields.filter((f) => (details[f.key] ?? "").trim()).map((f) => (
                  <Row key={f.key} label={lang === "ar" ? f.ar : f.en} value={details[f.key]} />
                ))}
              </dl>
              <div className="rounded-lg border border-border/60 p-3">
                <div className="text-caption font-semibold text-ink">{t("wizardWillHappen")}</div>
                <p className="mt-1 text-caption text-ink-soft">
                  {!shariahUiVisible(shariahMode) || !reviewRequested ? t("sh_submitEffectNoReview") : t("wizardSubmitEffect")}
                </p>
                <p className="mt-2 text-caption text-ink-soft">{t("ux_documentsAfterSubmit")}</p>
              </div>
            </div>
          )}

          <div className="mt-4 grid grid-cols-2 gap-3">
            <Button
              type="button"
              disabled={step === 1}
              onClick={() => setStep((s) => Math.max(1, s - 1))}
              className="min-h-11 rounded-md border border-border px-4 text-sm font-semibold text-ink disabled:opacity-40"
            >
              {t("wizardBack")}
            </Button>
            {step < 3 ? (
              <Button
                type="button"
                disabled={step === 1 ? !step1Ok : !step2Ok}
                onClick={() => setStep((s) => Math.min(3, s + 1))}
                className="min-h-11 rounded-md gold-gradient px-4 text-sm font-semibold text-ink disabled:opacity-50"
              >
                {t("wizardNext")}
              </Button>
            ) : (
              <Button
                type="button"
                disabled={mutation.isPending || !step1Ok || !step2Ok}
                onClick={() => mutation.mutate()}
                className="min-h-11 rounded-md gold-gradient px-4 text-sm font-semibold text-ink disabled:opacity-50"
              >
                {t("submitProduct")}
              </Button>
            )}
          </div>
        </div>
      )}
    </AppShell>
  );
}

function Row({ label, value }: { label: string; value: string }) {
  return (
    <div className="grid grid-cols-1 items-start gap-1 px-3 py-2 sm:grid-cols-2 sm:gap-3">
      <dt className="min-w-0 break-words text-ink-soft">{label}</dt>
      <dd className="min-w-0 whitespace-pre-wrap break-words font-semibold text-ink">{value}</dd>
    </div>
  );
}

function Field({ label, children, required }: { label: string; children: React.ReactNode; required?: boolean }) {
  const { t } = useI18n();
  return (
    <label className="block">
      <span className="mb-1 block text-caption font-medium text-ink-soft">{label}{required && <span className="ms-2 text-muted-foreground">({t("ux_required")})</span>}</span>
      {children}
    </label>
  );
}