/**
 * Sends a file from the browser straight to private storage with the one-time ticket the server got
 * for it (see modules/jobs/direct-upload.ts). It is the one request a browser needs to make to
 * storage, so the pages do not load the whole Supabase client for it: 62 KB less on every page with
 * an upload (DL-5935). It never writes over a file that is there: "already" says that an earlier try
 * arrived and only its answer got lost, "no_answer" that this one may have arrived too (DL-6217).
 */
export type StorageAnswer = "arrived" | "already" | "refused" | "no_answer";

export async function sendFile(
  bucket: "attachments" | "staff-documents",
  ticket: { path: string; token: string },
  file: File,
): Promise<StorageAnswer> {
  const base = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const key = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY;
  if (!base || !key) return "refused";
  const path = ticket.path.split("/").map(encodeURIComponent).join("/");
  const body = new FormData();
  // Storage reads the settings first, then the file, which has no name of its own.
  body.append("cacheControl", "3600");
  body.append("", file);
  try {
    const answer = await fetch(
      `${base}/storage/v1/object/upload/sign/${bucket}/${path}?token=${encodeURIComponent(ticket.token)}`,
      {
        method: "PUT",
        headers: { apikey: key, authorization: `Bearer ${key}`, "x-upsert": "false" },
        body,
      },
    );
    if (answer.ok) return "arrived";
    // Storage says 409 in the answer's text, whatever its own number is.
    const why = (await answer.json().catch(() => null)) as Record<string, unknown> | null;
    const isThere =
      answer.status === 409 ||
      String(why?.statusCode) === "409" ||
      /already exists/i.test(String(why?.message));
    return isThere ? "already" : "refused";
  } catch {
    return "no_answer";
  }
}

/** True when storage took the file just now. */
export const sendToTicket = async (...a: Parameters<typeof sendFile>): Promise<boolean> =>
  (await sendFile(...a)) === "arrived";
