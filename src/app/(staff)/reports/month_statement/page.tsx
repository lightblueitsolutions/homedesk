import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { dayIn } from "@/core/regional/days";
import { getFormats, getRegionalSettings } from "@/core/regional/server";
import { filtersFromQuery } from "@/modules/reports/model";
import { loadWords } from "@/modules/reports/server/data";
import { daysOf, monthFromQuery } from "@/modules/month-statement/model";
import { saveLeftShown } from "@/modules/month-statement/server/actions";
import { loadStatement } from "@/modules/month-statement/server/data";
import { StatementScreen } from "@/modules/month-statement/components/StatementScreen";
import "@/modules/campaign-reports/components/campaign-reports.css";

/** The file a person asks for here is made after the answer; a long one needs the time (DL-5823). */
export const maxDuration = 300;

export const metadata: Metadata = {
  title: `${t("monthStatement.title")} · ${t("shell.product.name")}`,
};

/** ?m=2026-11&b=<location>. The database decides what is shown, and to whom. */
export default async function Page({
  searchParams,
}: {
  searchParams: Promise<Record<string, string | string[] | undefined>>;
}) {
  const [me, query] = await Promise.all([requireStaff(), searchParams]);
  const db = await userClient();
  const [regional, words] = await Promise.all([
    getRegionalSettings(me.tenantId),
    loadWords(db, me.tenantId),
  ]);
  const today = dayIn(regional?.timeZone ?? "Asia/Kolkata");
  const month = monthFromQuery(query.m, today);
  const days = daysOf(month, today);
  const place = filtersFromQuery(query);
  const asked = { branchId: place.branch_id ?? null, typeLabel: place.type_label };
  // A location the person may not see falls back to what they do see, as in the other reports.
  const statement =
    (await loadStatement(db, days, asked)) ??
    (asked.branchId || asked.typeLabel ? await loadStatement(db, days, { branchId: null }) : null);
  if (!statement) return <p className="app-empty">{t("reports.noAccess")}</p>;
  return (
    <StatementScreen
      statement={statement}
      month={month}
      words={words}
      formats={await getFormats(me.tenantId, statement.branch_id)}
      isOwner={me.isOwner}
      saveLeft={saveLeftShown}
    />
  );
}
