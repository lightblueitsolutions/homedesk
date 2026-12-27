import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { PageHeader } from "@/core/ui";
import { MayChange } from "@/core/ui/may-change";
import { maySetting } from "@/core/permissions/settings-access";
import { requireScreen } from "@/modules/settings/server/frame";
import { userClient } from "@/core/auth/supabase";
import { loadMoneySettings } from "@/modules/money/server/data";
import {
  loadNamedMobiles,
  loadVoucherFormLists,
  loadVoucherList,
} from "@/modules/vouchers/server/data";
import {
  couponCodesCsv,
  makeCoupons,
  saveVoucher,
  switchVoucher,
} from "@/modules/vouchers/server/actions";
import { loadAudience } from "@/modules/announcements/server/data";
import { sendAnnouncement } from "@/modules/announcements/server/actions";
import { VoucherScreen } from "@/modules/vouchers/ui/VoucherScreen";
import "@/modules/vouchers/ui/vouchers.css";

export const metadata: Metadata = {
  title: `${t("vouchers.list.title")} · ${t("shell.product.name")}`,
};

/** Settings, Vouchers and coupons (Phase 3 section 5.2). The database checks the right again. */
export default async function VouchersSettingsPage() {
  const me = await requireScreen("vouchers", "/settings/vouchers");
  const db = await userClient();
  const vouchers = maySetting(me, "vouchers", "view") ? await loadVoucherList(db) : null;
  if (!vouchers)
    return (
      <>
        <PageHeader title={t("vouchers.list.title")} />
        <p>{t("vouchers.list.managersOnly")}</p>
      </>
    );
  const [lists, money, named, audience] = await Promise.all([
    loadVoucherFormLists(db, me.tenantId, me.branchIds),
    loadMoneySettings(db, me.tenantId),
    loadNamedMobiles(db, [...new Set(vouchers.flatMap((v) => v.named_customer_ids))]),
    loadAudience(db),
  ]);
  return (
    <>
      <PageHeader title={t("vouchers.list.title")} />
      <p>{t("vouchers.list.intro")}</p>
      <MayChange ok={maySetting(me, "vouchers", "manage")}>
        <VoucherScreen
          vouchers={vouchers}
          workspaces={lists.workspaces}
          branches={lists.branches}
          roles={lists.roles}
          named={named}
          timeZone={money.timeZone}
          currency={money.currency}
          now={new Date().toISOString()}
          actions={{
            save: saveVoucher,
            switchOn: switchVoucher,
            makeCoupons,
            downloadCodes: couponCodesCsv,
          }}
          tellStaff={audience ? { audience, send: sendAnnouncement } : null}
        />
      </MayChange>
    </>
  );
}
