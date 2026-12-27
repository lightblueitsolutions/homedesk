import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { requireStaff } from "@/core/auth/access";
import { moduleOn } from "@/core/auth/company-plan";
import { userClient } from "@/core/auth/supabase";
import { t } from "@/core/i18n";
import { noteExpiryReminder } from "@/modules/loyalty/server/actions";
import { loadPointsEnding } from "@/modules/loyalty/server/data";
import { PointsEnding } from "@/modules/loyalty/ui/PointsEnding";

export const metadata: Metadata = {
  title: `${t("loyalty.ending.title")} · ${t("shell.product.name")}`,
};

/** Who loses loyalty points in the next 7 days (DL-6418). The database decides who may see it. */
export default async function PointsEndingPage() {
  await requireStaff("customers.view");
  if (!(await moduleOn("loyalty"))) notFound();
  return (
    <PointsEnding data={await loadPointsEnding(await userClient())} remind={noteExpiryReminder} />
  );
}
