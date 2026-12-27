import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { FieldCashScreen } from "@/modules/money/components/FieldCashScreen";
import { loadMoneySettings } from "@/modules/money/server/data";
import type { MyCash } from "@/modules/money/model";
import { confirmHandover, loadMyCash } from "@/app/(staff)/money/actions";
import "@/modules/money/components/money.css";

export const metadata: Metadata = {
  title: `${t("money.field.title")} · ${t("shell.product.name")}`,
};

/** Field staff: cash in hand and handing it over at the desk, phone first. */
export default async function FieldCashPage() {
  const me = await requireStaff();
  const db = await userClient();
  const [settings, mine] = await Promise.all([
    loadMoneySettings(db, me.tenantId),
    db.rpc("money_my_cash"),
  ]);
  const cash = (mine.data as MyCash | null) ?? null;
  // Never a zero in place of an answer: the person may be holding cash.
  if (!cash)
    return (
      <div className="app-stack money-field">
        <h1 className="heading">{t("money.field.title")}</h1>
        <p className="money-errors" role="alert">
          {t("money.due.failed")}
        </p>
      </div>
    );
  return (
    <FieldCashScreen
      initial={cash}
      currency={settings.currency}
      actions={{ refresh: loadMyCash, confirm: confirmHandover }}
    />
  );
}
