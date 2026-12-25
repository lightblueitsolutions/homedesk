import { getAccess } from "@/core/auth/access";
import { reply } from "@/core/auth/route";
import { userClient } from "@/core/auth/supabase";
import { companyExportLines } from "@/modules/export/server/export";

// The Owner's full download (review S2-4, DL-1529): every company record as one NDJSON file. Also
// open to the Owner of a company scheduled for removal, whose session allows only this and /export.
// Vercel Pro (in place since Dec 2026) allows 300 seconds; the file still ends with {"type":"end"}
// so a cut file is recognisable. A background download is built with the Phase 2 downloads
// (audit PERF-01, DL-5350, docs/backlog.md).
export const maxDuration = 300;

export async function GET() {
  const access = await getAccess();
  if (!access || access.kind !== "staff") return reply({ error: "not_signed_in" }, 401);
  if (!access.isOwner) return reply({ error: "forbidden" }, 403);
  const createdAt = new Date().toISOString();
  const lines = await companyExportLines(await userClient(), {
    company: access.company,
    createdAt,
  });
  if (!lines) return reply({ error: "forbidden" }, 403);
  const encoder = new TextEncoder();
  const stream = new ReadableStream<Uint8Array>({
    async pull(controller) {
      const next = await lines.next();
      if (next.done) controller.close();
      else controller.enqueue(encoder.encode(next.value));
    },
  });
  return new Response(stream, {
    headers: {
      "Content-Type": "application/x-ndjson; charset=utf-8",
      "Content-Disposition": `attachment; filename="homedesk-company-data-${createdAt.slice(0, 10)}.ndjson"`,
      "Cache-Control": "no-store",
    },
  });
}
