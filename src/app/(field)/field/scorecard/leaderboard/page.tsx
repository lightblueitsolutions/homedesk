import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { LeaderboardPage } from "@/modules/scorecards/server/pages";

export const metadata: Metadata = {
  title: `${t("scorecards.leaderboard.title")} · ${t("shell.product.name")}`,
};

/** Field staff: the leaderboard, while the Owner has it switched on. */
export default function Page({
  searchParams,
}: {
  searchParams: Promise<Record<string, string | string[] | undefined>>;
}) {
  return <LeaderboardPage base="/field/scorecard" query={searchParams} />;
}
