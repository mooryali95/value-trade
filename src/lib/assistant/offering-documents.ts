/**
 * Pure filter deciding which offering documents the investor assistant may
 * read. Only documents of a PUBLISHED instrument whose source submission has
 * reached the `listed` status are eligible; documents of unpublished,
 * pending, approved-but-not-listed or rejected submissions are never exposed.
 */
export const MAX_ASSISTANT_PDFS = 3;
export const MAX_ASSISTANT_PDF_BYTES = 8 * 1024 * 1024;

export type OfferingBrand = { published: boolean | null; source_submission_id: string | null };
export type OfferingSubmission = { id: string; status: string | null };
export type OfferingFile = {
  submission_id: string;
  file_name: string;
  file_path: string;
  mime_type: string | null;
  size_bytes: number | null;
  created_at: string;
};

/** True only when the brand is published and its source submission is listed. */
export function isDisclosedSubmission(brand: OfferingBrand | null | undefined, sub: OfferingSubmission | null | undefined): boolean {
  return !!brand && brand.published === true && !!brand.source_submission_id && !!sub
    && sub.id === brand.source_submission_id && sub.status === "listed";
}

/**
 * Splits the submission's files into those that may be listed to the model
 * and the (≤3, ≤8 MB, PDF) subset that may be attached in full.
 * Returns empty lists when the submission is not disclosed.
 */
export function selectOfferingDocuments(
  brand: OfferingBrand | null | undefined,
  sub: OfferingSubmission | null | undefined,
  files: readonly OfferingFile[] | null | undefined,
): { listed: OfferingFile[]; attachable: OfferingFile[] } {
  if (!isDisclosedSubmission(brand, sub)) return { listed: [], attachable: [] };
  const listed = (files ?? []).filter((f) => f.submission_id === sub!.id);
  const attachable = listed
    .filter((f) => f.mime_type === "application/pdf" && (f.size_bytes ?? 0) > 0 && (f.size_bytes ?? 0) <= MAX_ASSISTANT_PDF_BYTES)
    .slice(0, MAX_ASSISTANT_PDFS);
  return { listed, attachable };
}
