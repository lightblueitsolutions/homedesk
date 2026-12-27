import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { readAnswer } from "@/core/auth/link-read";
import { MyEarningsScreen } from "@/modules/earnings/components/MyEarningsScreen";
import { monthOf, type Mine } from "@/modules/earnings/model";
import { loadMoneySettings, todayIn } from "@/modules/money/server/data";
import { disputeLine, loadMine } from "../actions";
import { MyPromoterPayCard } from "@/modules/referrals/components/MyPromoterPayCard";
import type { PromoterPayPage } from "@/modules/referrals/model";

export const metadata: Metadata = {
  title: `${t("earnings.mine.title")} · ${t("shell.product.name")}`,
};

/** My earnings: every staff member's own incentives (the same screen as on the field phone). */
export default async function MyEarningsPage() {
  const me = await requireStaff();
  const db = await userClient();
  const settings = await loadMoneySettings(db, me.tenantId);
  const month = monthOf(todayIn(settings.timeZone));
  const [mine, calc, promoterPay] = await Promise.all([
    db.rpc("earnings_mine", { p_month: month }),
    db.rpc("incentive_calculator_options"),
    // A staff promoter's own promoter pay (Phase 3 section 7, DL-1400).
    db.rpc("promoter_pay_list", { p_month: month, p_status: null, p_mine: true }),
  ]);
  const myPromoterPay = (promoterPay.data as PromoterPayPage | null) ?? null;
  const calcData = calc.data as { is_on?: boolean; departments?: unknown[] } | null;
  // The link shows only when the calculator is on and has at least one plan for this person.
  const calcOn = Boolean(calcData?.is_on && calcData.departments?.length);
  return (
    <div className="app-stack">
      <MyEarningsScreen
        initial={readAnswer<Mine>("earnings_mine", mine)}
        month={month}
        currency={settings.currency}
        load={loadMine}
        dispute={disputeLine}
        calculatorHref={calcOn ? "/earnings/calculator" : undefined}
      />
      {myPromoterPay ? (
        <MyPromoterPayCard page={myPromoterPay} currency={settings.currency} />
      ) : null}
    </div>
  );
}
