import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { loadCredits, loadMessages } from "@/modules/sms/server/data";
import { OwnerSmsScreen } from "@/modules/sms/ui/OwnerSmsScreen";
import { loadMoneySettings } from "@/modules/money/server/data";
import { loadSmsSwitches } from "@/modules/sms-options/server/data";
import { saveSmsSwitches } from "@/modules/sms-options/server/actions";
import { SmsOptionsPanel } from "@/modules/sms-options/ui/SmsOptionsPanel";
import { isSmsConfigured } from "@/modules/sms/server/gateway";
import { SmsNotSetUpNotice } from "@/modules/sms/ui/SmsNotSetUpNotice";

export const metadata: Metadata = {
  title: `${t("sms.owner.title")} · ${t("shell.product.name")}`,
};

/** The Owner's SMS credits (Phase 3 section 3.2). Others see a short note: the numbers are the Owner's. */
export default async function SmsCreditsPage() {
  const me = await requireStaff();
  const db = await userClient();
  const settings = await loadMoneySettings(db, me.tenantId);
  const [credits, messages, switches] = me.isOwner
    ? await Promise.all([
        loadCredits(db, me.tenantId),
        loadMessages(db, me.tenantId),
        loadSmsSwitches(db, me.tenantId),
      ])
    : [null, [], null];
  // Without a provider the options would switch on things that cannot send (audit FEAT-03).
  const ready = isSmsConfigured();
  return (
    <div className="app-stack">
      {ready ? null : <SmsNotSetUpNotice where="sms" />}
      <OwnerSmsScreen credits={credits} messages={messages} timeZone={settings.timeZone} />
      {switches && ready ? <SmsOptionsPanel initial={switches} save={saveSmsSwitches} /> : null}
    </div>
  );
}
