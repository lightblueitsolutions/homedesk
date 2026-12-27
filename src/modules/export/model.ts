/** One full company download, as the page gets it (public.company_downloads). */
export interface CompanyDownload {
  id: string;
  asked_at: string;
  status: "queued" | "preparing" | "ready" | "failed" | "expired";
  error: string | null;
  rows: number | null;
  expires_at: string | null;
  /** Photos and documents in all; null until the records are copied. */
  files: number | null;
  files_done: number | null;
  missing: number | null;
  parts: { no: number; bytes: number }[];
}
export interface CompanyDownloads {
  has_email: boolean;
  has_password: boolean;
  downloads: CompanyDownload[];
}

export const isBeingMade = (d: CompanyDownload | undefined): boolean =>
  d?.status === "queued" || d?.status === "preparing";
