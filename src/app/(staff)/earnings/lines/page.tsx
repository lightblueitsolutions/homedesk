import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { LinesScreen } from "@/modules/earnings/components/LinesScreen";
import { LINE_FILTERS, type LineFilter, type LinesPage } from "@/modules/earnings/model";
import { loadMoneySettings } from "@/modules/money/server/data";
import {
  approveLines,
  correctLine,
  decideDispute,
  loadLines,
  previewSettle,
  rejectLines,
  settleLines,
} from "../actions";

export const metadata: Metadata = {
  title: `${t("earnings.lines.title")} · ${t("shell.product.name")}`,
};

/** Incentive lines: approvers, branch managers (their branches), the Owner, and settlers. */
export default async function IncentiveLinesPage({
  searchParams,
}: {
  searchParams: Promise<{ status?: string }>;
}) {
  const me = await requireStaff();
  const [db, query] = await Promise.all([userClient(), searchParams]);
  // Approvers open on what waits for them; people who only settle open on approved lines. A notice about
  // a dispute opens on the disputed ones.
  const asked = LINE_FILTERS.find((f) => f === query.status);
  const status: LineFilter =
    asked ?? (me.isOwner || "earnings.approve" in me.permissions ? "pending_approval" : "approved");
  const [settings, lines] = await Promise.all([
    loadMoneySettings(db, me.tenantId),
    db.rpc("earnings_lines", {
      p_status: status,
      p_staff_id: null,
      p_month: null,
      p_branch_id: null,
    }),
  ]);
  return (
    <LinesScreen
      initial={(lines.data as LinesPage | null) ?? null}
      initialFilters={{ status, staffId: null, month: null, branchId: null }}
      currency={settings.currency}
      actions={{
        load: loadLines,
        approve: approveLines,
        reject: rejectLines,
        settle: settleLines,
        previewSettle,
        decide: decideDispute,
        correct: correctLine,
      }}
    />
  );
}
