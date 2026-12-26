import { randomUUID } from "node:crypto";
import { can, getAccess } from "@/core/auth/access";
import { readRequest, reply } from "@/core/auth/route";
import { currentSessionId } from "@/core/auth/sign-in";
import { userClient } from "@/core/auth/supabase";
import { keyedDoor } from "@/core/idempotency/server";
import { getFormats } from "@/core/regional/server";
import { FILE_PIECE, resultDocument } from "@/modules/matching/server/file";
import { loadRows, loadUpload } from "@/modules/matching/server/data";
import { isUuid } from "@/modules/money/model";
import { isFileFormat } from "@/modules/reports/model";
import { FILE_TYPES, writeFile } from "@/modules/reports/server/make";

// A saved bill comparison as a PDF, Excel or CSV file (DL-6003), made by the reports' file writers.
// The database decides who may have it and writes the download in the audit trail; every line is
// read as the person who asks. The file is complete before the first byte is sent, so a file is never
// cut short; it is sent in pieces, because one answer may hold no more than a few megabytes at once.
export const maxDuration = 300;

export async function POST(request: Request, { params }: { params: Promise<{ id: string }> }) {
  const asked = await readRequest(request);
  if (!asked.ok) return asked.response;
  const [me, sessionId, { id }] = await Promise.all([getAccess(), currentSessionId(), params]);
  if (!me || me.kind !== "staff" || !sessionId) return reply({ error: "not_signed_in" }, 401);
  const format = asked.body.format;
  if (!isUuid(id) || !isFileFormat(format)) return reply({ error: "value_invalid" }, 400);
  if (!can(me, "insights.reconciliation_upload") || !can(me, "insights.export_data"))
    return reply({ error: "not_allowed" }, 403);

  const { error } = await keyedDoor(
    "reconciliation_action",
    sessionId,
    asked.visitor.ip,
    "file",
    { id, format },
    randomUUID(),
  );
  if (error)
    return error.code === "42501"
      ? reply({ error: "not_allowed" }, 403)
      : reply({ error: "failed" }, 500);

  try {
    const db = await userClient();
    const upload = await loadUpload(db, id);
    if (!upload) return reply({ error: "not_allowed" }, 403);
    const formats = await getFormats(me.tenantId, upload.branch_id);
    const doc = resultDocument(
      upload,
      (kind, piece) => loadRows(db, id, kind, piece + 1, FILE_PIECE),
      formats,
      { company: me.company, by: me.fullName, at: new Date().toISOString(), words: me.words },
    );
    const parts: Uint8Array[] = [];
    await writeFile(format, doc, formats, (bytes) => void parts.push(bytes));
    let next = 0;
    return new Response(
      new ReadableStream<Uint8Array>({
        pull(controller) {
          const part = parts[next++];
          if (part) controller.enqueue(part);
          else controller.close();
        },
      }),
      {
        headers: {
          "Content-Type": FILE_TYPES[format],
          "Content-Disposition": "attachment",
          "Cache-Control": "no-store",
        },
      },
    );
  } catch (e) {
    console.error("bill matching file failed", id, e);
    return reply({ error: "failed" }, 500);
  }
}
