import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { OwnReportForm } from "@/modules/reports/components/OwnReportForm";
import { loadOwnReports, loadWords } from "@/modules/reports/server/data";
import { loadOwnForm } from "@/modules/reports/server/own-form";

export const metadata: Metadata = {
  title: `${t("reports.own.editTitle")} · ${t("shell.product.name")}`,
};

/** Only the person who made a report may change it. */
export default async function Page({ params }: { params: Promise<{ id: string }> }) {
  const me = await requireStaff();
  const { id } = await params;
  const db = await userClient();
  const [form, own, words] = await Promise.all([
    loadOwnForm(db),
    loadOwnReports(db),
    loadWords(db, me.tenantId),
  ]);
  const report = own?.find((r) => r.id === id && r.is_mine);
  if (!form || !report) return <p className="app-empty">{t("reports.noAccess")}</p>;
  return <OwnReportForm {...form} report={report} words={words} />;
}
