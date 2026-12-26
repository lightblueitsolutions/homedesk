import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { OrdersPage } from "@/modules/scorecards/server/pages";

export const metadata: Metadata = {
  title: `${t("scorecards.mine.title")} · ${t("shell.product.name")}`,
};

/** Field staff: the orders behind one number. */
export default function Page({
  searchParams,
}: {
  searchParams: Promise<Record<string, string | string[] | undefined>>;
}) {
  return <OrdersPage base="/field/scorecard" jobPath="/field/jobs" query={searchParams} />;
}
