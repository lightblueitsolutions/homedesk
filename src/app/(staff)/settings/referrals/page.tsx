import { getRegionalSettings } from "@/core/regional/server";
import { requireScreen } from "@/modules/settings/server/frame";
import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { userClient } from "@/core/auth/supabase";
import { loadMoneySettings } from "@/modules/money/server/data";
import { ReferralSettingsScreen } from "@/modules/referrals/components/ReferralSettingsScreen";
import type { PromotersPage, ReferralSettings, VoucherChoice } from "@/modules/referrals/model";
import { savePromoter, saveReferralSettings } from "../../referrals/actions";
import { maySetting } from "@/core/permissions/settings-access";

export const metadata: Metadata = {
  title: `${t("referrals.settings.title")} · ${t("shell.product.name")}`,
};

/** Referral settings and promoters (Phase 3 section 7). "Manage loyalty settings" only. */
export default async function ReferralSettingsPage() {
  const me = await requireScreen("referrals", "/settings/referrals");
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
    // Only vouchers the new customer can really use on a later bill (DL-1462); the database checks
    // the same on save.
    db
      .from("vouchers")
      .select("id, name")
      .eq("tenant_id", me.tenantId)
      .eq("is_active", true)
      .eq("is_coupon", false)
      .in("audience", ["everyone", "vip"])
      .gt("valid_to", new Date().toISOString())
      .order("name"),
  ]);
  // Never "off" in place of an answer: the page would offer to save it.
  if (row.error) throw row.error;
  const s = (row.data as (ReferralSettings & { is_loyalty_on: boolean }) | null) ?? null;
  return (
    <ReferralSettingsScreen
      countryCode={(await getRegionalSettings(me.tenantId))?.phoneCountryCode ?? ""}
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
      canEdit={maySetting(me, "referrals", "manage")}
      actions={{ save: saveReferralSettings, savePromoter }}
    />
  );
}
