import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { DeskStatementScreen } from "@/modules/money/components/DeskStatementScreen";
import { loadMoneySettings, todayIn } from "@/modules/money/server/data";
import type { DeskStatement } from "@/modules/money/model";
import { loadDeskStatement } from "../actions";

export const metadata: Metadata = {
  title: `${t("money.statement.title")} · ${t("shell.product.name")}`,
};

/** Desk statement: Level 1 sees their own, Level 2 anyone's in their branches. */
export default async function DeskStatementPage() {
  const me = await requireStaff();
  const db = await userClient();
  const settings = await loadMoneySettings(db, me.tenantId);
  const day = todayIn(settings.timeZone);
  const { data } = await db.rpc("money_desk_statement", { p_day: day, p_staff_id: null });
  return (
    <DeskStatementScreen
      initial={(data as DeskStatement | null) ?? null}
      day={day}
      currency={settings.currency}
      timeZone={settings.timeZone}
      load={loadDeskStatement}
    />
  );
}
