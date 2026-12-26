import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { getFormats } from "@/core/regional/server";
import { ResultScreen } from "@/modules/matching/components/ResultScreen";
import { kindToShow, pageOf } from "@/modules/matching/model";
import { loadRows, loadUpload, mayDownload } from "@/modules/matching/server/data";
import { isUuid } from "@/modules/money/model";
import "@/modules/matching/components/matching.css";

export const metadata: Metadata = {
  title: `${t("matching.title")} · ${t("shell.product.name")}`,
};

/** One saved comparison: ?show=<kind>&page=N. The database decides who sees it. */
export default async function MatchingResultPage({
  params,
  searchParams,
}: {
  params: Promise<{ id: string }>;
  searchParams: Promise<{ show?: string; page?: string }>;
}) {
  const me = await requireStaff("insights.reconciliation_upload");
  const [{ id }, q] = await Promise.all([params, searchParams]);
  const db = await userClient();
  const upload = isUuid(id) ? await loadUpload(db, id) : null;
  if (!upload) return <p className="app-empty">{t("matching.result.missing")}</p>;
  const kind = kindToShow(upload, q.show);
  const page = pageOf(q.page);
  const [rows, formats, download] = await Promise.all([
    loadRows(db, id, kind, page),
    getFormats(me.tenantId, upload.branch_id),
    mayDownload(db, id),
  ]);
  return (
    <ResultScreen
      upload={upload}
      kind={kind}
      rows={rows}
      page={page}
      formats={formats}
      mayDownload={download}
    />
  );
}
