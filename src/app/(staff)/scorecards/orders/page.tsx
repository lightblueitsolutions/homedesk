import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { OrdersPage } from "@/modules/scorecards/server/pages";

export const metadata: Metadata = {
  title: `${t("scorecards.title")} · ${t("shell.product.name")}`,
};

/** The orders behind one number of a scorecard. */
export default function Page({
  searchParams,
}: {
  searchParams: Promise<Record<string, string | string[] | undefined>>;
}) {
  return <OrdersPage base="/scorecards" jobPath="/jobs" query={searchParams} />;
}
