import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { ReportListScreen } from "@/modules/reports/components/ReportListScreen";
import {
  loadOwnOptions,
  loadOwnReports,
  loadReportList,
  loadWords,
} from "@/modules/reports/server/data";

export const metadata: Metadata = { title: `${t("reports.nav")} · ${t("shell.product.name")}` };

/** Every report this person may open, by group. The database makes the list. */
export default async function Page() {
  const me = await requireStaff();
  const db = await userClient();
  const [list, own, options, words] = await Promise.all([
    loadReportList(db),
    loadOwnReports(db),
    loadOwnOptions(db),
    loadWords(db, me.tenantId),
  ]);
  if (!list) return <p className="app-empty">{t("reports.noAccess")}</p>;
  return (
    <ReportListScreen
      list={list}
      own={own ?? []}
      canMake={(options?.bases.length ?? 0) > 0}
      words={words}
    />
  );
}
