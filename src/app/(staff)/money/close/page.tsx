import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { DayCloseScreen } from "@/modules/money/components/DayCloseScreen";
import { loadMoneyBranches, loadMoneySettings } from "@/modules/money/server/data";
import { openDayClose, type DayClosePreview } from "@/modules/money/model";
import { isDay, isUuid } from "@/modules/reports/model";
import { closeDay, loadDayClose } from "../actions";

export const metadata: Metadata = {
  title: `${t("money.close.title")} · ${t("shell.product.name")}`,
};

/**
 * Day-end close, one per branch per day. The database decides who may close which branch.
 * ?branch= and ?day= open a day that is still to be closed (the morning briefing, DL-6012).
 */
export default async function DayClosePage({
  searchParams,
}: {
  searchParams: Promise<Record<string, string | string[] | undefined>>;
}) {
  const me = await requireStaff();
  const asked = await searchParams;
  const db = await userClient();
  const [settings, branches] = await Promise.all([
    loadMoneySettings(db, me.tenantId),
    loadMoneyBranches(db),
  ]);
  const picked = isUuid(asked.branch)
    ? branches.find((b) => b.can_close && b.id === asked.branch)
    : undefined;
  const first = picked ?? branches.find((b) => b.can_close) ?? null;
  const preview = first
    ? await openDayClose(
        async (day) => {
          const { data } = await db.rpc("money_day_close_preview", {
            p_branch_id: first.id,
            p_day: day,
          });
          return (data as DayClosePreview | null) ?? null;
        },
        picked && isDay(asked.day) ? asked.day : null,
      )
    : null;
  return (
    <DayCloseScreen
      branches={branches}
      initialBranchId={first?.id ?? ""}
      initial={preview}
      currency={settings.currency}
      actions={{ load: loadDayClose, close: closeDay }}
    />
  );
}
