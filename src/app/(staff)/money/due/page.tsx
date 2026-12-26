import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { t } from "@/core/i18n";
import { requireStaff, type StaffAccess } from "@/core/auth/access";
import { PageHeader } from "@/core/ui";
import { userClient } from "@/core/auth/supabase";
import { BalanceDueScreen } from "@/modules/money/components/BalanceDueScreen";
import { loadMoneySettings } from "@/modules/money/server/data";
import type { BalanceDue } from "@/modules/money/model";
import { loadBalanceDue, loadBillsToCheck } from "../actions";
import { markBillPhotoSeen } from "../bill-photos";

export const metadata: Metadata = {
  title: `${t("money.due.title")} · ${t("shell.product.name")}`,
};

/** The office of a location (DL-5706), as app.money_balance_branch_ids asks; the database decides. */
const mayOpen = (me: StaffAccess): boolean =>
  me.isOwner ||
  me.permissions["money.record_payment"] === "full" ||
  "money.view_all_cash" in me.permissions;

/** Who still owes and who is owed money, one location at a time. The database decides who may see it. */
export default async function BalanceDuePage() {
  const me = await requireStaff();
  const db = await userClient();
  const [settings, first] = await Promise.all([
    loadMoneySettings(db, me.tenantId),
    db.rpc("money_balance_due", { p_branch_id: null }),
  ]);
  const data = (first.data as BalanceDue | null) ?? null;
  if (!data) {
    if (!mayOpen(me)) notFound();
    return (
      <div className="app-stack money-screen">
        <PageHeader title={t("money.due.title")} breadcrumbs={[t("money.nav.group")]} />
        {first.error ? (
          <p className="money-errors" role="alert">
            {t("money.due.failed")}
          </p>
        ) : (
          <p className="money-muted">{t("money.due.noBranch")}</p>
        )}
      </div>
    );
  }
  return (
    <BalanceDueScreen
      initial={data}
      initialToCheck={await loadBillsToCheck(data.branch_id)}
      currency={settings.currency}
      actions={{ load: loadBalanceDue, seen: markBillPhotoSeen }}
    />
  );
}
