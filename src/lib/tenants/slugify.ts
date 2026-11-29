/** Company slug from an English name (moved verbatim from access-requests, LFS-1). */
export function slugify(nameEn: string): string {
  return (
    nameEn
      .toLowerCase()
      .trim()
      .replace(/[^a-z0-9]+/g, "-")
      .replace(/(^-|-$)/g, "")
      .slice(0, 40) || "company"
  );
}
