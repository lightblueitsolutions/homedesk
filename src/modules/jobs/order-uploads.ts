// Order uploads (P1-M8, DL-400): the shapes the screens use and the plain rules they repeat.
// The database is the real check (type, size, limit, person, stage).

/** Platform ceiling: the private file store refuses anything larger (DL-409). */
export const ORDER_UPLOAD_CEILING_MB = 5;
export const ORDER_UPLOAD_MAX_BYTES = ORDER_UPLOAD_CEILING_MB * 1024 * 1024;

/** The largest file a rule allows, in bytes (the company's choice, never above the ceiling). */
export function maxBytesFor(maxFileMb: number | undefined): number {
  const mb = Number.isInteger(maxFileMb)
    ? Math.min(Math.max(maxFileMb as number, 1), ORDER_UPLOAD_CEILING_MB)
    : ORDER_UPLOAD_CEILING_MB;
  return mb * 1024 * 1024;
}

/** Accepted types and the stored extension. PDF only where the rule allows "photos or PDF". */
export const ORDER_UPLOAD_EXTENSIONS: Record<string, string> = {
  "image/jpeg": "jpg",
  "image/png": "png",
  "image/webp": "webp",
  "image/heic": "heic",
  "application/pdf": "pdf",
};

export type OrderUploadFileKind = "photo" | "photo_or_pdf";

export interface OrderUploadFile {
  id: string;
  file_name: string | null;
  mime_type: string;
  size_bytes: number;
  storage_path: string;
  at: string;
  by: string | null;
  is_stored: boolean;
  can_remove: boolean;
  /** Sent by the customer with the booking: not the file the work asks for (DL-6424). */
  from_customer?: boolean;
}

/** What public.order_uploads returns for one order. */
export type OrderUploads =
  | { is_on: false }
  | {
      is_on: true;
      is_mandatory: boolean;
      file_kind: OrderUploadFileKind;
      instruction: string | null;
      max_files: number;
      /** Largest file in MB, set by the company (1 to the ceiling). */
      max_file_mb: number;
      required_stage_name: string | null;
      is_missing: boolean;
      /** The only counted file of a mandatory rule once the order is past the stage: kept. */
      is_locked: boolean;
      can_add: boolean;
      files: OrderUploadFile[];
    };

/** The file picker's accept list for a rule. */
export function acceptFor(kind: OrderUploadFileKind): string {
  const images = "image/jpeg,image/png,image/webp,image/heic";
  return kind === "photo_or_pdf" ? `${images},application/pdf` : images;
}

/** The type check the screen does before sending (the database checks again). */
export function isAcceptedFile(
  kind: OrderUploadFileKind,
  mime: string,
  size: number,
  maxFileMb?: number,
): boolean {
  if (size <= 0 || size > maxBytesFor(maxFileMb)) return false;
  if (mime === "application/pdf") return kind === "photo_or_pdf";
  return mime in ORDER_UPLOAD_EXTENSIONS;
}

/** All places are taken. A photo from the customer takes none. */
export function isFull(u: Extract<OrderUploads, { is_on: true }>): boolean {
  return u.files.filter((f) => !f.from_customer).length >= u.max_files;
}

/** Room left for more files (only files in use count). */
export function canAddMore(u: Extract<OrderUploads, { is_on: true }>): boolean {
  return u.can_add && !isFull(u);
}
