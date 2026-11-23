import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { MyEarningsScreen } from "@/modules/earnings/components/MyEarningsScreen";
import { monthOf, type Mine } from "@/modules/earnings/model";
import { loadMoneySettings, todayIn } from "@/modules/money/server/data";
import { loadMine } from "../actions";

export const metadata: Metadata = {
  title: `${t("earnings.mine.title")} · ${t("shell.product.name")}`,
};

/** My earnings: every staff member's own incentives (the same screen as on the field phone). */
export default async function MyEarningsPage() {
  const me = await requireStaff();
  const db = await userClient();
  const settings = await loadMoneySettings(db, me.tenantId);
  const month = monthOf(todayIn(settings.timeZone));
  const [{ data }, calc] = await Promise.all([
    db.rpc("earnings_mine", { p_month: month }),
    db.rpc("incentive_calculator_options"),
  ]);
  const calcData = calc.data as { is_on?: boolean; departments?: unknown[] } | null;
  // The link shows only when the calculator is on and has at least one plan for this person.
  const calcOn = Boolean(calcData?.is_on && calcData.departments?.length);
  return (
    <MyEarningsScreen
      initial={(data as Mine | null) ?? null}
      month={month}
      currency={settings.currency}
      load={loadMine}
      calculatorHref={calcOn ? "/earnings/calculator" : undefined}
    />
  );
}
