import type { Metadata } from "next";
import { PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { getFormats } from "@/core/regional/server";
import { HistoryList } from "@/modules/matching/components/HistoryList";
import { MatchScreen } from "@/modules/matching/components/MatchScreen";
import { pageOf } from "@/modules/matching/model";
import { loadHistory, loadPlaces } from "@/modules/matching/server/data";
import { todayIn } from "@/modules/money/server/data";
import "@/modules/matching/components/matching.css";
import { matchBills } from "./actions";

export const metadata: Metadata = {
  title: `${t("matching.title")} · ${t("shell.product.name")}`,
};

/** Bill matching (Phase 2 section 11.4): a new comparison, and the earlier ones. ?page=N */
export default async function MatchingPage({
  searchParams,
}: {
  searchParams: Promise<{ page?: string }>;
}) {
  const me = await requireStaff("insights.reconciliation_upload");
  const page = pageOf((await searchParams).page);
  const db = await userClient();
  const [places, history, formats] = await Promise.all([
    loadPlaces(db, me.tenantId),
    loadHistory(db, page),
    getFormats(me.tenantId),
  ]);
  return (
    <div className="app-stack match">
      <PageHeader title={t("matching.title")} breadcrumbs={[t("matching.breadcrumb")]} />
      <p className="match-muted">{t("matching.intro")}</p>
      {places.length ? (
        <MatchScreen
          places={places}
          today={todayIn(formats.settings.timeZone)}
          submit={matchBills}
        />
      ) : (
        <p className="app-empty">{t("matching.noPlaces")}</p>
      )}
      <HistoryList history={history} page={page} formats={formats} />
    </div>
  );
}
