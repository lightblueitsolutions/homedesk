import { keyed, type WithKey } from "@/core/idempotency/keyed";
// Sending a file straight from the browser to private storage (review of PR 36, B1).
//
// A file sent through a server action is capped at 1 MB by Next.js (and about 4.5 MB by Vercel),
// so ordinary phone photos (2 to 6 MB) never arrived. Now the server only records the file (the
// database checks the person, the order, the type, the size and the limit, and logs it) and asks
// storage, AS THE SIGNED-IN PERSON, for a one-time upload ticket for that record's own path:
// storage grants it only when its rules allow this person to add that exact recorded file. The
// browser then sends the file straight to storage with that ticket. No service key is ever used,
// and the bucket still enforces its 5 MB limit and file types. If the upload fails, the record
// is cleared away ("Upload not finished or not accepted").
import { fitPhoto } from "@/core/files/fit-photo";
import { sendFile } from "@/core/files/send-to-ticket";

export interface UploadTicket {
  attachmentId: string;
  path: string;
  token: string;
  /** The picture is there already: an earlier try arrived, only its answer got lost. */
  isStored?: boolean;
}

export type TicketResult<E extends string = string> =
  { ok: true; data: UploadTicket } | { ok: false; errors: E[] };

export interface FileMeta {
  jobId: string;
  purpose?: string;
  fileName: string;
  mimeType: string;
  size: number;
}

export function metaOf(jobId: string, file: File, purpose?: string): FileMeta {
  return { jobId, purpose, fileName: file.name, mimeType: file.type, size: file.size };
}

/** What storage says when a picture of this name is there already. */
export function isAlreadyStored(error: unknown): boolean {
  const e = (error ?? {}) as { status?: unknown; statusCode?: unknown; message?: unknown };
  return (
    String(e.statusCode ?? e.status ?? "") === "409" ||
    /already exists/i.test(String(e.message ?? ""))
  );
}

/**
 * Records the file, then sends it straight to storage. `again` is for a sender that tries the same
 * file until it arrives (the phone's queue, DL-6217): every try carries the same key, so it is one
 * record however often the line drops, and a try that got no answer leaves that record in place.
 */
export async function uploadDirect<E extends string>(
  prepare: WithKey<(meta: FileMeta) => Promise<TicketResult<E>>>,
  abandon: WithKey<(attachmentId: string) => Promise<unknown>>,
  meta: FileMeta,
  file: File,
  again?: { key: string },
): Promise<
  | { ok: true; data: undefined; attachmentId: string }
  | { ok: false; errors: (E | "failed")[]; isLost?: boolean }
> {
  // One key for this file's record (a repeat of the tap records it once), another for the undo.
  const ticket = await (again
    ? prepare(meta, again.key)
    : keyed(prepare, "DirectUpload.uploadDirect.prepare")(meta));
  if (!ticket.ok) return ticket;
  const sent = ticket.data.isStored ? "already" : await sendFile("attachments", ticket.data, file);
  if (sent !== "arrived" && sent !== "already") {
    const isLost = sent === "no_answer";
    if (again && isLost) return { ok: false, errors: ["failed"], isLost };
    await keyed(
      abandon,
      "DirectUpload.uploadDirect.abandon",
    )(ticket.data.attachmentId).catch(() => undefined);
    return { ok: false, errors: ["failed"] };
  }
  return { ok: true, data: undefined, attachmentId: ticket.data.attachmentId };
}

/** Same as uploadDirect, reading the job, purpose and file from a form. */
export async function uploadForm<E extends string>(
  prepare: WithKey<(meta: FileMeta) => Promise<TicketResult<E>>>,
  abandon: WithKey<(attachmentId: string) => Promise<unknown>>,
  form: FormData,
) {
  const file = form.get("file");
  const jobId = form.get("jobId");
  const purpose = form.get("purpose");
  if (!(file instanceof File) || typeof jobId !== "string")
    return { ok: false as const, errors: ["failed" as const] };
  const sent = await fitPhoto(file);
  return uploadDirect(
    prepare,
    abandon,
    metaOf(jobId, sent, typeof purpose === "string" ? purpose : undefined),
    sent,
  );
}

/** What an order photo may be; the server and the storage check the same again. */
export const ORDER_PHOTO_MB = 5;
/** How many photos of its own an order holds; the database counts the same. */
export const ORDER_PHOTO_MAX = 5;
export const ORDER_PHOTO_TYPES = [
  "image/jpeg",
  "image/png",
  "image/webp",
  "image/heic",
  "image/heif",
];

/**
 * A company's own photo detail (DL-5409): the photo joins the order's photos, then fills the detail.
 * When the detail is refused, the photo is taken off again, so a try never uses up a place. After an
 * answer that got lost it stays: the detail may have been saved.
 */
export async function savePhotoDetail<E extends string>(
  actions: {
    prepareUpload: WithKey<(meta: FileMeta) => Promise<TicketResult<E>>>;
    abandonUpload: WithKey<(attachmentId: string) => Promise<unknown>>;
    setValue: WithKey<
      (input: {
        jobId: string;
        fieldId: string;
        value: string;
        reason: null;
      }) => Promise<{ ok: true; data: unknown } | { ok: false; errors: E[] }>
    >;
  },
  jobId: string,
  fieldId: string,
  picked: File,
): Promise<
  | { ok: true; data: unknown }
  | { ok: false; errors: (E | "failed" | "file_too_big" | "photo_type_invalid")[] }
> {
  const file = await fitPhoto(picked);
  if (file.size > ORDER_PHOTO_MB * 1024 * 1024) return { ok: false, errors: ["file_too_big"] };
  if (!ORDER_PHOTO_TYPES.includes(file.type)) return { ok: false, errors: ["photo_type_invalid"] };
  const sent = await uploadDirect(
    actions.prepareUpload,
    actions.abandonUpload,
    metaOf(jobId, file, "job_photo"),
    file,
  );
  if (!sent.ok) return sent;
  const saved = await keyed(
    actions.setValue,
    "DirectUpload.savePhotoDetail.setValue",
  )({
    jobId,
    fieldId,
    value: sent.attachmentId,
    reason: null,
  });
  if (!saved.ok && !(saved.errors as string[]).includes("failed"))
    await keyed(
      actions.abandonUpload,
      "DirectUpload.savePhotoDetail.abandonUpload",
    )(sent.attachmentId).catch(() => undefined);
  return saved;
}
