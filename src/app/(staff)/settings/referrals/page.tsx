import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { can, requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { loadMoneySettings } from "@/modules/money/server/data";
import { ReferralSettingsScreen } from "@/modules/referrals/components/ReferralSettingsScreen";
import type { PromotersPage, ReferralSettings, VoucherChoice } from "@/modules/referrals/model";
import { savePromoter, saveReferralSettings } from "../../referrals/actions";

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: `${t("referrals.settings.title")} · ${t("shell.product.name")}`,
};

/** Referral settings and promoters (Phase 3 section 7). "Manage loyalty settings" only. */
export default async function ReferralSettingsPage() {
  const me = await requireStaff("loyalty.manage_settings");
  const db = await userClient();
  const [settings, row, promoters, vouchers] = await Promise.all([
    loadMoneySettings(db, me.tenantId),
    db
      .from("loyalty_settings")
      .select(
        "is_loyalty_on, is_referrals_on, referrer_reward_points, new_customer_reward, new_customer_reward_points, new_customer_voucher_id, promoter_pay_amount",
      )
      .eq("tenant_id", me.tenantId)
      .maybeSingle(),
    db.rpc("promoters_list"),
    db.from("vouchers").select("id, name").eq("tenant_id", me.tenantId).order("name"),
  ]);
  const s = (row.data as (ReferralSettings & { is_loyalty_on: boolean }) | null) ?? null;
  return (
    <ReferralSettingsScreen
      settings={
        s ?? {
          is_referrals_on: false,
          referrer_reward_points: "100",
          new_customer_reward: "none",
          new_customer_reward_points: null,
          new_customer_voucher_id: null,
          promoter_pay_amount: null,
        }
      }
      isLoyaltyOn={Boolean(s?.is_loyalty_on)}
      promoters={(promoters.data as PromotersPage | null) ?? null}
      vouchers={(vouchers.data as VoucherChoice[] | null) ?? []}
      currency={settings.currency}
      canEdit={can(me, "loyalty.manage_settings")}
      actions={{ save: saveReferralSettings, savePromoter }}
    />
  );
}
