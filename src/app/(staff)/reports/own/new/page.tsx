import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { OwnReportForm } from "@/modules/reports/components/OwnReportForm";
import { loadWords } from "@/modules/reports/server/data";
import { loadOwnForm } from "@/modules/reports/server/own-form";

export const metadata: Metadata = {
  title: `${t("reports.own.make")} · ${t("shell.product.name")}`,
};

export default async function Page() {
  const me = await requireStaff();
  const db = await userClient();
  const [form, words] = await Promise.all([loadOwnForm(db), loadWords(db, me.tenantId)]);
  if (!form) return <p className="app-empty">{t("reports.noAccess")}</p>;
  return <OwnReportForm {...form} words={words} />;
}
