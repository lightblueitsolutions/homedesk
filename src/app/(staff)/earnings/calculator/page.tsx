import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { CalculatorScreen } from "@/modules/incentive-calculator/components/CalculatorScreen";
import { loadCalculatorPage } from "@/modules/incentive-calculator/server/page-data";
import { loadMonth } from "./actions";

export const metadata: Metadata = {
  title: `${t("incentiveCalculator.title")} · ${t("shell.product.name")}`,
};

/** The incentive calculator for staff on a desk (the same screen as on the field phone). */
export default async function IncentiveCalculatorPage() {
  const me = await requireStaff();
  const data = await loadCalculatorPage(await userClient(), me.tenantId);
  return (
    <CalculatorScreen
      {...data}
      loadMonth={loadMonth}
      settingsHref="/settings/incentive-calculator"
    />
  );
}
