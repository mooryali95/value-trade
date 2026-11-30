import { useServerFn } from "@tanstack/react-start";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useEffect, useId, useState } from "react";
import { toast } from "sonner";
import { LiveRegion } from "@/components/live-region";
import { Button } from "@/components/ui/button";
import { Switch } from "@/components/ui/switch";
import {
  AlertDialog,
  AlertDialogAction,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
} from "@/components/ui/alert-dialog";
import { useI18n, type Key } from "@/lib/i18n";
import { errorCode, useErrorMessage } from "@/hooks/use-error-message";
import { PENDING_DB_UPDATE } from "@/lib/db/missing-object";
import {
  getInstitutionAdmin,
  updateInstitutionSettings,
  type InstitutionAdminRow,
} from "@/lib/admin/institution.functions";
import {
  SHARIAH_MODES,
  SHARIAH_TRADING_EFFECTS,
  leavingMandatory,
  validateSettingsInput,
  type SettingsInput,
  type ShariahMode,
  type ShariahTradingEffect,
} from "@/lib/shariah/settings";

/**
 * Institution names + Shariah settings, shown inside /workspace (no dedicated
 * route, so src/routeTree.gen.ts stays untouched). Renders nothing unless the
 * caller is platform_admin or an institution admin; errors stay inside the
 * section so the workspace itself is never broken by it.
 */
export function InstitutionSettingsSection() {
  const { t } = useI18n();
  const getFn = useServerFn(getInstitutionAdmin);
  const q = useQuery({ queryKey: ["institution-admin"], queryFn: () => getFn(), retry: false });
  const [savePending, setSavePending] = useState(false);

  if (q.isLoading || q.isError || !q.data?.canAdmin) return null;
  const pending = q.data.pendingDbUpdate || savePending;

  return (
    <section aria-labelledby="inst-settings-title" className="mt-10 space-y-4 border-t border-border/60 pt-8">
      <div>
        <div className="text-caption font-semibold text-ink-soft">{t("inst_eyebrow")}</div>
        <h2 id="inst-settings-title" className="text-xl font-bold text-ink">{t("inst_title")}</h2>
        <p className="mt-1 max-w-2xl text-sm text-ink-soft">{t("inst_intro")}</p>
      </div>
      <InstitutionList
        institutions={q.data.institutions}
        pending={pending}
        onPendingDb={() => setSavePending(true)}
      />
    </section>
  );
}

/**
 * Shared body of the workspace section and the /admin/ops institution tab, so
 * the pending/read-only logic cannot drift. While the database update is
 * pending the empty-state text is never shown: an empty list then means
 * "not readable yet", not "no institutions".
 */
export function InstitutionList({
  institutions,
  pending,
  onPendingDb,
}: {
  institutions: InstitutionAdminRow[];
  pending: boolean;
  onPendingDb: () => void;
}) {
  const { t } = useI18n();
  return (
    <>
      {pending && <PendingDbNotice />}
      {institutions.length === 0
        ? !pending && <p className="text-sm text-ink-soft">{t("inst_emptyDesc")}</p>
        : institutions.map((inst) => (
            <InstitutionForm key={inst.id} inst={inst} readOnly={pending} onPendingDb={onPendingDb} />
          ))}
    </>
  );
}

const MODE_LABEL: Record<ShariahMode, Key> = {
  disabled: "inst_modeDisabled",
  optional: "inst_modeOptional",
  mandatory: "inst_modeMandatory",
};
const MODE_HINT: Record<ShariahMode, Key> = {
  disabled: "inst_modeDisabledHint",
  optional: "inst_modeOptionalHint",
  mandatory: "inst_modeMandatoryHint",
};
const EFFECT_LABEL: Record<ShariahTradingEffect, Key> = {
  block_buys: "inst_effectBlockBuys",
  none: "inst_effectNone",
};

export function PendingDbNotice() {
  const { t } = useI18n();
  return (
    <div role="note" className="rounded-lg border border-state-pending/40 bg-state-pending/8 p-4 text-sm text-ink">
      <div className="font-semibold">{t("inst_pendingDbTitle")}</div>
      <p className="mt-1 text-ink-soft">{t("inst_pendingDbUpdate")}</p>
    </div>
  );
}

function toInput(inst: InstitutionAdminRow): SettingsInput {
  return {
    institutionId: inst.id,
    nameAr: inst.nameAr,
    nameEn: inst.nameEn,
    mode: inst.settings.mode,
    defaultRequired: inst.settings.defaultRequired,
    rescreenIntervalMonths: inst.settings.rescreenIntervalMonths,
    tradingEffect: inst.settings.tradingEffect,
  };
}

export function InstitutionForm({
  inst,
  readOnly,
  onPendingDb,
}: {
  inst: InstitutionAdminRow;
  readOnly: boolean;
  onPendingDb: () => void;
}) {
  const { t, lang } = useI18n();
  const id = useId();
  const qc = useQueryClient();
  const errorMessage = useErrorMessage();
  const updateFn = useServerFn(updateInstitutionSettings);
  const [v, setV] = useState<SettingsInput>(() => toInput(inst));
  const [announce, setAnnounce] = useState("");
  const [confirmOpen, setConfirmOpen] = useState(false);
  useEffect(() => setV(toInput(inst)), [inst]);
  const invalid = validateSettingsInput(v);
  const dirty = JSON.stringify(v) !== JSON.stringify(toInput(inst));

  const m = useMutation({
    mutationFn: () => updateFn({ data: v }),
    onSuccess: () => {
      toast.success(t("inst_saved"));
      setAnnounce(t("inst_saved"));
      qc.invalidateQueries({ queryKey: ["institution-admin"] });
      qc.invalidateQueries({ queryKey: ["shariah-gates"] });
    },
    onError: (e: unknown) => {
      if (errorCode(e) === PENDING_DB_UPDATE) onPendingDb();
      const msg = errorMessage(e);
      toast.error(msg);
      setAnnounce(msg);
    },
  });

  const input = "w-full rounded-md border border-border bg-background px-3 py-2 text-sm disabled:opacity-60";
  const title = lang === "ar" ? inst.nameAr : inst.nameEn;

  return (
    <form
      aria-labelledby={`${id}-title`}
      className="space-y-4 rounded-xl border border-border/60 bg-card p-6"
      onSubmit={(e) => {
        e.preventDefault();
        if (invalid || !dirty || readOnly) return;
        // Leaving mandatory relaxes the listing gate: confirm explicitly first.
        if (leavingMandatory(inst.settings.mode, v.mode)) setConfirmOpen(true);
        else m.mutate();
      }}
    >
      <LiveRegion message={announce} />
      <h3 id={`${id}-title`} className="text-lg font-semibold text-ink">
        {title} <span dir="ltr" className="font-mono text-caption text-ink-soft">({inst.slug})</span>
      </h3>

      <fieldset className="grid gap-3 sm:grid-cols-2" disabled={readOnly || m.isPending}>
        <legend className="sr-only">{t("inst_names")}</legend>
        <label className="block space-y-1">
          <span className="text-caption font-semibold text-ink">{t("nameAr")}</span>
          <input dir="rtl" required maxLength={160} value={v.nameAr} onChange={(e) => setV({ ...v, nameAr: e.target.value })} className={input} />
        </label>
        <label className="block space-y-1">
          <span className="text-caption font-semibold text-ink">{t("nameEn")}</span>
          <input dir="ltr" required maxLength={160} value={v.nameEn} onChange={(e) => setV({ ...v, nameEn: e.target.value })} className={input} />
        </label>
      </fieldset>

      <fieldset className="space-y-2 rounded-lg border border-border/60 p-3" disabled={readOnly || m.isPending}>
        <legend className="px-1 text-caption font-semibold text-ink">{t("inst_mode")}</legend>
        {SHARIAH_MODES.map((mode) => (
          <label key={mode} className="flex items-start gap-2 text-sm">
            <input
              type="radio"
              name={`${id}-mode`}
              value={mode}
              checked={v.mode === mode}
              onChange={() => setV({ ...v, mode })}
              aria-describedby={`${id}-mode-${mode}`}
              className="mt-1"
            />
            <span>
              <span className="font-semibold text-ink">{t(MODE_LABEL[mode])}</span>
              <span id={`${id}-mode-${mode}`} className="block text-caption text-ink-soft">{t(MODE_HINT[mode])}</span>
            </span>
          </label>
        ))}
      </fieldset>

      <fieldset className="grid gap-3 sm:grid-cols-2" disabled={readOnly || m.isPending || v.mode === "disabled"}>
        <legend className="sr-only">{t("inst_reviewSettings")}</legend>
        <div className="flex items-start justify-between gap-3 rounded-lg border border-border/60 p-3 sm:col-span-2">
          <div className="min-w-0">
            <label htmlFor={`${id}-default`} className="text-sm font-semibold text-ink">{t("inst_defaultRequired")}</label>
            <p id={`${id}-default-hint`} className="mt-1 text-caption text-ink-soft">{t("inst_defaultRequiredHint")}</p>
          </div>
          <Switch
            id={`${id}-default`}
            aria-describedby={`${id}-default-hint`}
            checked={v.defaultRequired}
            disabled={readOnly || m.isPending || v.mode !== "optional"}
            onCheckedChange={(c) => setV({ ...v, defaultRequired: Boolean(c) })}
          />
        </div>
        <label className="block space-y-1">
          <span className="text-caption font-semibold text-ink">{t("inst_rescreen")}</span>
          <input
            type="number"
            inputMode="numeric"
            min={1}
            max={60}
            step={1}
            value={Number.isFinite(v.rescreenIntervalMonths) ? v.rescreenIntervalMonths : ""}
            onChange={(e) => setV({ ...v, rescreenIntervalMonths: e.target.valueAsNumber })}
            aria-invalid={invalid === "INVALID_INTERVAL" || undefined}
            className={input}
          />
          <span className="block text-caption text-ink-soft">{t("inst_rescreenHint")}</span>
        </label>
        <label className="block space-y-1">
          <span className="text-caption font-semibold text-ink">{t("inst_tradingEffect")}</span>
          <select
            value={v.tradingEffect}
            onChange={(e) => setV({ ...v, tradingEffect: e.target.value as ShariahTradingEffect })}
            className={input}
          >
            {SHARIAH_TRADING_EFFECTS.map((eff) => (
              <option key={eff} value={eff}>{t(EFFECT_LABEL[eff])}</option>
            ))}
          </select>
        </label>
      </fieldset>

      {invalid && dirty && (
        <p className="text-caption text-state-rejected">
          {t(invalid === "INVALID_INTERVAL" ? "inst_errInterval" : "errInvalidInput")}
        </p>
      )}
      <p className="text-caption text-ink-soft">{t("inst_auditNote")}</p>
      <div className="flex justify-end">
        <Button
          type="submit"
          disabled={readOnly || !dirty || Boolean(invalid) || m.isPending}
          className="min-h-11 rounded-md gold-gradient px-4 text-sm font-semibold text-ink disabled:opacity-50"
        >
          {t("inst_save")}
        </Button>
      </div>
      <AlertDialog open={confirmOpen} onOpenChange={setConfirmOpen}>
        <AlertDialogContent>
          <AlertDialogHeader>
            <AlertDialogTitle>{t("inst_leaveMandatoryTitle")}</AlertDialogTitle>
            <AlertDialogDescription>{t("inst_leaveMandatoryDesc")}</AlertDialogDescription>
          </AlertDialogHeader>
          <AlertDialogFooter>
            <AlertDialogCancel>{t("cancel")}</AlertDialogCancel>
            <AlertDialogAction
              onClick={() => {
                setConfirmOpen(false);
                m.mutate();
              }}
            >
              {t("inst_leaveMandatoryConfirm")}
            </AlertDialogAction>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
    </form>
  );
}
