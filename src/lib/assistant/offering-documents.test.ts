import { describe, expect, it } from "vitest";
import { MAX_ASSISTANT_PDF_BYTES, isDisclosedSubmission, selectOfferingDocuments, type OfferingFile } from "./offering-documents";

const brand = { published: true, source_submission_id: "s1" };
const sub = { id: "s1", status: "listed" };
const file = (o: Partial<OfferingFile> = {}): OfferingFile => ({
  submission_id: "s1", file_name: "p.pdf", file_path: "c/s1/p.pdf", mime_type: "application/pdf", size_bytes: 1000, created_at: "2026-01-01", ...o,
});

describe("isDisclosedSubmission", () => {
  it("requires a published brand and a listed source submission", () => {
    expect(isDisclosedSubmission(brand, sub)).toBe(true);
    expect(isDisclosedSubmission({ ...brand, published: false }, sub)).toBe(false);
    expect(isDisclosedSubmission({ ...brand, source_submission_id: null }, sub)).toBe(false);
    expect(isDisclosedSubmission(brand, { id: "s2", status: "listed" })).toBe(false);
    for (const status of ["pending", "approved", "rejected", null]) expect(isDisclosedSubmission(brand, { id: "s1", status })).toBe(false);
    expect(isDisclosedSubmission(null, sub)).toBe(false);
    expect(isDisclosedSubmission(brand, null)).toBe(false);
  });
});

describe("selectOfferingDocuments", () => {
  it("returns nothing for undisclosed submissions", () => {
    expect(selectOfferingDocuments(brand, { id: "s1", status: "approved" }, [file()])).toEqual({ listed: [], attachable: [] });
    expect(selectOfferingDocuments({ ...brand, published: false }, sub, [file()])).toEqual({ listed: [], attachable: [] });
  });
  it("drops files belonging to other submissions", () => {
    const r = selectOfferingDocuments(brand, sub, [file(), file({ submission_id: "other" })]);
    expect(r.listed).toHaveLength(1);
    expect(r.attachable).toHaveLength(1);
  });
  it("attaches only non-empty PDFs within the size limit, at most 3", () => {
    const files = [
      file({ mime_type: "image/png" }),
      file({ size_bytes: MAX_ASSISTANT_PDF_BYTES + 1 }),
      file({ size_bytes: 0 }),
      file({ file_name: "a" }), file({ file_name: "b" }), file({ file_name: "c" }), file({ file_name: "d" }),
    ];
    const r = selectOfferingDocuments(brand, sub, files);
    expect(r.listed).toHaveLength(7);
    expect(r.attachable.map((f) => f.file_name)).toEqual(["a", "b", "c"]);
  });
  it("handles null file lists", () => {
    expect(selectOfferingDocuments(brand, sub, null)).toEqual({ listed: [], attachable: [] });
  });
});
