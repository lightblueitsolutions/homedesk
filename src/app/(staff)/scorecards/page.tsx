import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { ScorecardPage } from "@/modules/scorecards/server/pages";

export const metadata: Metadata = {
  title: `${t("scorecards.title")} · ${t("shell.product.name")}`,
};

/** My scorecard, or the card of somebody else (Phase 2 section 9). */
export default function Page({
  searchParams,
}: {
  searchParams: Promise<Record<string, string | string[] | undefined>>;
}) {
  return <ScorecardPage base="/scorecards" query={searchParams} />;
}
