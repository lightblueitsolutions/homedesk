import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { CashOverviewScreen } from "@/modules/money/components/CashOverviewScreen";
import { loadMoneySettings } from "@/modules/money/server/data";
import { loadMoneyCharts } from "@/modules/money/server/charts";
import type { CashOverview, PayLaterList } from "@/modules/money/model";
import { payLaterTile } from "@/modules/money/tiles";
import { loadCashOverview, loadOverviewCharts, reverseHandover } from "../actions";

export const metadata: Metadata = {
  title: `${t("money.overview.title")} · ${t("shell.product.name")}`,
};

/** Cash overview, Level 2 only ("View all cash and overdue"). */
export default async function CashOverviewPage() {
  const me = await requireStaff("money.view_all_cash");
  const db = await userClient();
  const [settings, overview] = await Promise.all([
    loadMoneySettings(db, me.tenantId),
    db.rpc("money_cash_overview", { p_branch_id: null }),
  ]);
  const data = (overview.data as CashOverview | null) ?? null;
  if (!data) notFound();
  const [charts, payLater] = await Promise.all([
    loadMoneyCharts(
      db,
      data.branches.map((b) => b.id),
      settings.timeZone,
    ),
    // Pay Later is kept for the whole company, not per branch; read as the person (the list's
    // own rule lets "View all cash" read it). Only its totals reach the screen (DL-2183).
    db.rpc("pay_later_list", { p_search: null, p_owing_only: true }),
  ]);
  return (
    <CashOverviewScreen
      initial={data}
      currency={settings.currency}
      timeZone={settings.timeZone}
      charts={charts}
      customerPlural={settings.customerPlural ?? "Customers"}
      customerSingular={settings.customerSingular ?? "Customer"}
      payLater={payLater.error ? null : payLaterTile(payLater.data as PayLaterList | null)}
      actions={{ load: loadCashOverview, reverse: reverseHandover, charts: loadOverviewCharts }}
    />
  );
}
