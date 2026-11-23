import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { loadCredits, loadMessages } from "@/modules/sms/server/data";
import { OwnerSmsScreen } from "@/modules/sms/ui/OwnerSmsScreen";
import { loadMoneySettings } from "@/modules/money/server/data";

export const metadata: Metadata = {
  title: `${t("sms.owner.title")} · ${t("shell.product.name")}`,
};

/** The Owner's SMS credits (Phase 3 section 3.2). Others see a short note: the numbers are the Owner's. */
export default async function SmsCreditsPage() {
  const me = await requireStaff();
  const db = await userClient();
  const settings = await loadMoneySettings(db, me.tenantId);
  const [credits, messages] = me.isOwner
    ? await Promise.all([loadCredits(db, me.tenantId), loadMessages(db, me.tenantId)])
    : [null, []];
  return <OwnerSmsScreen credits={credits} messages={messages} timeZone={settings.timeZone} />;
}
