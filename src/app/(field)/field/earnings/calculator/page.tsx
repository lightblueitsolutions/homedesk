import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { CalculatorScreen } from "@/modules/incentive-calculator/components/CalculatorScreen";
import { loadCalculatorPage } from "@/modules/incentive-calculator/server/page-data";
import { loadMonth } from "@/app/(staff)/earnings/calculator/actions";

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: `${t("incentiveCalculator.title")} · ${t("shell.product.name")}`,
};

/** Field staff: the incentive calculator on the phone. */
export default async function FieldIncentiveCalculatorPage() {
  const me = await requireStaff();
  const data = await loadCalculatorPage(await userClient(), me.tenantId);
  return <CalculatorScreen {...data} loadMonth={loadMonth} />;
}
