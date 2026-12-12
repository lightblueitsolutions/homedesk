import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { PageHeader } from "@/core/ui";
import { maySetting } from "@/core/permissions/settings-access";
import { requireScreen } from "@/modules/settings/server/frame";
import { userClient } from "@/core/auth/supabase";
import { loadLoyaltySettings } from "@/modules/loyalty/server/data";
import { saveLoyaltySettings } from "@/modules/loyalty/server/actions";
import { LoyaltySettingsForm } from "@/modules/loyalty/ui/LoyaltySettingsForm";
import { loadVipAmount } from "@/modules/vouchers/server/data";
import { saveVipSettings } from "@/modules/vouchers/server/actions";
import { VipAmountForm } from "@/modules/vouchers/ui/Vip";

export const metadata: Metadata = {
  title: `${t("loyalty.settings.title")} · ${t("shell.product.name")}`,
};

/** Settings, Loyalty points (Phase 3 section 4.1). The database checks the right again on save. */
export default async function LoyaltySettingsPage() {
  const me = await requireScreen("loyalty", "/settings/loyalty");
  const db = await userClient();
  const [settings, workspaces, vipAmount] = await Promise.all([
    loadLoyaltySettings(db, me.tenantId),
    db.from("workspaces").select("id, name").eq("tenant_id", me.tenantId).order("name"),
    loadVipAmount(db, me.tenantId),
  ]);
  return (
    <>
      <PageHeader title={t("loyalty.settings.title")} />
      <p>{t("loyalty.settings.intro")}</p>
      {!maySetting(me, "loyalty", "view") || !settings ? (
        <p>{t("loyalty.settings.ownerOnly")}</p>
      ) : (
        <>
          <LoyaltySettingsForm
            initial={settings}
            workspaces={(workspaces.data ?? []) as { id: string; name: string }[]}
            save={saveLoyaltySettings}
          />
          <VipAmountForm initial={vipAmount} save={saveVipSettings} />
        </>
      )}
    </>
  );
}
