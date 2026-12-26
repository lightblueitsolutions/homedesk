/**
 * Sends a file from the browser straight to private storage with the one-time ticket the server got
 * for it (see modules/jobs/direct-upload.ts). It is the one request a browser needs to make to
 * storage, so the pages do not load the whole Supabase client for it: 62 KB less on every page with
 * an upload (DL-5935). True when storage took the file; it never writes over a file that is there.
 */
export async function sendToTicket(
  bucket: "attachments" | "staff-documents",
  ticket: { path: string; token: string },
  file: File,
): Promise<boolean> {
  const base = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const key = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY;
  if (!base || !key) return false;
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
    return answer.ok;
  } catch {
    return false;
  }
}
