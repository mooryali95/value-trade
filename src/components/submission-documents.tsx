import { useServerFn } from "@tanstack/react-start";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useRef, useState } from "react";
import { toast } from "sonner";
import { Paperclip, DownloadSimple, Trash } from "@phosphor-icons/react";
import { useI18n } from "@/lib/i18n";
import { useErrorMessage } from "@/hooks/use-error-message";
import { Button } from "@/components/ui/button";
import {
  listSubmissionDocuments,
  uploadSubmissionDocument,
  getSubmissionDocumentContent,
  deleteSubmissionDocument,
} from "@/lib/submissions/documents.functions";

const MAX_BYTES = 10 * 1024 * 1024;

function toBase64(file: File): Promise<string> {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onerror = () => reject(new Error("READ_FAILED"));
    reader.onload = () => {
      const result = String(reader.result ?? "");
      resolve(result.slice(result.indexOf(",") + 1));
    };
    reader.readAsDataURL(file);
  });
}

export function SubmissionDocuments({
  submissionId,
  canUpload = false,
  canDelete = false,
}: {
  submissionId: string;
  canUpload?: boolean;
  canDelete?: boolean;
}) {
  const { t, lang } = useI18n();
  const errorMessage = useErrorMessage();
  const qc = useQueryClient();
  const fileRef = useRef<HTMLInputElement>(null);
  const [busy, setBusy] = useState(false);

  const listFn = useServerFn(listSubmissionDocuments);
  const uploadFn = useServerFn(uploadSubmissionDocument);
  const contentFn = useServerFn(getSubmissionDocumentContent);
  const deleteFn = useServerFn(deleteSubmissionDocument);

  const { data, isLoading, isError, refetch } = useQuery({
    queryKey: ["submission-docs", submissionId],
    queryFn: () => listFn({ data: { submissionId } }),
  });

  const mapError = (e: unknown) => {
    const msg = e instanceof Error ? e.message : "Error";
    if (msg === "FILE_TOO_LARGE") return t("fileTooLarge");
    if (msg === "FILE_TYPE_NOT_ALLOWED") return t("fileTypeNotAllowed");
    if (msg === "FORBIDDEN") return t("permissionRequired");
    return errorMessage(e);
  };

  const upload = useMutation({
    mutationFn: async (file: File) => {
      if (file.size > MAX_BYTES) throw new Error("FILE_TOO_LARGE");
      const content = await toBase64(file);
      return uploadFn({
        data: {
          submissionId,
          fileName: file.name,
          mimeType: file.type || "application/pdf",
          content,
        },
      });
    },
    onSuccess: () => {
      toast.success(t("documentUploaded"));
      qc.invalidateQueries({ queryKey: ["submission-docs", submissionId] });
    },
    onError: (e) => toast.error(mapError(e)),
    onSettled: () => setBusy(false),
  });

  const remove = useMutation({
    mutationFn: (documentId: string) => deleteFn({ data: { documentId } }),
    onSuccess: () => {
      toast.success(t("documentDeleted"));
      qc.invalidateQueries({ queryKey: ["submission-docs", submissionId] });
    },
    onError: (e) => toast.error(mapError(e)),
  });

  const open = async (documentId: string) => {
    try {
      // The file is fetched through the permission check each time; the
      // temporary address below only works inside this browser tab session.
      const { content, mimeType, fileName } = await contentFn({ data: { documentId } });
      const bytes = Uint8Array.from(atob(content), (c) => c.charCodeAt(0));
      const url = URL.createObjectURL(new Blob([bytes], { type: mimeType }));
      const opened = window.open(url, "_blank", "noopener,noreferrer");
      if (!opened) {
        const a = document.createElement("a");
        a.href = url;
        a.download = fileName;
        a.rel = "noopener";
        document.body.appendChild(a);
        a.click();
        a.remove();
      }
      window.setTimeout(() => URL.revokeObjectURL(url), 60_000);
    } catch (e) {
      toast.error(mapError(e));
    }
  };

  const rows = data ?? [];

  return (
    <div className="rounded-lg border border-border/60 bg-secondary/20 p-3">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="flex items-center gap-2 text-caption font-semibold text-ink">
          <Paperclip size={14} aria-hidden />
          {t("documents")}{data ? ` (${rows.length})` : ""}
        </div>
        {canUpload && (
          <>
            <input
              ref={fileRef}
              type="file"
              aria-label={t("attachDocument")}
              accept="application/pdf,image/png,image/jpeg,image/webp"
              className="sr-only"
              onChange={(e) => {
                const file = e.target.files?.[0];
                if (!file) return;
                setBusy(true);
                upload.mutate(file);
                e.target.value = "";
              }}
            />
            <Button variant="outline"
              type="button"
              disabled={busy || upload.isPending}
              onClick={() => fileRef.current?.click()}
              className="min-h-11 px-3 text-caption font-semibold"
            >
              {upload.isPending ? t("loading") : t("attachDocument")}
            </Button>
          </>
        )}
      </div>

      <p className="mt-1 text-caption text-ink-soft">{t("documentsHint")}</p>

      {isLoading ? (
        <div role="status" className="mt-2 text-caption text-ink-soft">{t("loading")}</div>
      ) : isError ? (
        <div className="mt-3 space-y-2">
          <p role="alert" className="text-caption text-state-rejected">{t("loadFailed")}</p>
          <Button variant="outline" className="min-h-11" onClick={() => refetch()}>{t("tryAgain")}</Button>
        </div>
      ) : rows.length === 0 ? (
        <div className="mt-2 text-caption text-ink-soft">{t("noDocuments")}</div>
      ) : (
        <ul className="mt-2 divide-y divide-border/40">
          {rows.map((d) => (
            <li key={d.id} className="flex items-center justify-between gap-2 py-2">
              <div className="min-w-0">
                <div className="break-all text-caption font-medium text-ink">{d.file_name}</div>
                <div className="text-[10px] text-ink-soft">
                  {Math.round(Number(d.size_bytes ?? 0) / 1024)} KB ·{" "}
                  {new Date(d.created_at).toLocaleDateString(lang === "ar" ? "ar" : "en-US")}
                </div>
              </div>
              <div className="flex shrink-0 gap-1">
                <Button variant="outline" size="icon"
                  type="button"
                  aria-label={`${t("download")} ${d.file_name}`}
                  onClick={() => open(d.id)}
                  title={`${t("download")} ${d.file_name}`}
                  className="min-h-11 min-w-11 text-ink"
                >
                  <DownloadSimple size={14} aria-hidden />
                </Button>
                {canDelete && (
                  <Button variant="outline" size="icon"
                    type="button"
                    aria-label={`${t("delete")} ${d.file_name}`}
                    disabled={remove.isPending}
                    onClick={() => remove.mutate(d.id)}
                    title={`${t("delete")} ${d.file_name}`}
                    className="min-h-11 min-w-11 border-state-rejected/40 text-state-rejected"
                  >
                    <Trash size={14} aria-hidden />
                  </Button>
                )}
              </div>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}
