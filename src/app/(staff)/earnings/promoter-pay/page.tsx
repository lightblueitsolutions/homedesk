import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { loadMoneySettings } from "@/modules/money/server/data";
import { PromoterPayScreen } from "@/modules/referrals/components/PromoterPayScreen";
import type { PromoterPayPage } from "@/modules/referrals/model";
import { decidePromoterPay, loadPromoterPay, settlePromoterPay } from "../../referrals/actions";

export const metadata: Metadata = {
  title: `${t("referrals.pay.title")} · ${t("shell.product.name")}`,
};

/** Promoter pay: approve, reject and mark settled. The database decides which lines each person sees. */
export default async function PromoterPayPage() {
  const me = await requireStaff();
  const db = await userClient();
  const [settings, page] = await Promise.all([
    loadMoneySettings(db, me.tenantId),
    db.rpc("promoter_pay_list", { p_month: null, p_status: null, p_mine: false }),
  ]);
  return (
    <PromoterPayScreen
      initial={(page.data as PromoterPayPage | null) ?? null}
      currency={settings.currency}
      actions={{ load: loadPromoterPay, decide: decidePromoterPay, settle: settlePromoterPay }}
    />
  );
}
