import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { TeamPage } from "@/modules/scorecards/server/pages";

export const metadata: Metadata = {
  title: `${t("scorecards.team.title")} · ${t("shell.product.name")}`,
};

/** The scorecards of a location. */
export default function Page({
  searchParams,
}: {
  searchParams: Promise<Record<string, string | string[] | undefined>>;
}) {
  return <TeamPage base="/scorecards" query={searchParams} />;
}
