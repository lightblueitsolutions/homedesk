import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { readAnswer } from "@/core/auth/link-read";
import { MyEarningsScreen } from "@/modules/earnings/components/MyEarningsScreen";
import { monthOf, type Mine } from "@/modules/earnings/model";
import { loadMoneySettings, todayIn } from "@/modules/money/server/data";
import { disputeLine, loadMine } from "@/app/(staff)/earnings/actions";
import "@/modules/earnings/components/earnings.css";

export const metadata: Metadata = {
  title: `${t("earnings.mine.title")} · ${t("shell.product.name")}`,
};

/** Field staff: my earnings on the phone (Phase 1 section 10.1). */
export default async function FieldEarningsPage() {
  const me = await requireStaff();
  const db = await userClient();
  const settings = await loadMoneySettings(db, me.tenantId);
  const month = monthOf(todayIn(settings.timeZone));
  const [mine, calc] = await Promise.all([
    db.rpc("earnings_mine", { p_month: month }),
    db.rpc("incentive_calculator_options"),
  ]);
  const calcData = calc.data as { is_on?: boolean; departments?: unknown[] } | null;
  // The link shows only when the calculator is on and has at least one plan for this person.
  const calcOn = Boolean(calcData?.is_on && calcData.departments?.length);
  return (
    <MyEarningsScreen
      initial={readAnswer<Mine>("earnings_mine", mine)}
      month={month}
      currency={settings.currency}
      load={loadMine}
      dispute={disputeLine}
      calculatorHref={calcOn ? "/field/earnings/calculator" : undefined}
    />
  );
}
