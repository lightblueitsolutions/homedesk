import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { can, requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { BranchFormats } from "@/core/regional/BranchFormats";
import { loadSettings } from "@/modules/jobs/server/data";
import { isUuid, parseDay } from "@/modules/today/model";
import { loadDailySheet } from "@/modules/today/server/data";
import { DailySheetScreen } from "@/modules/today/components/DailySheetScreen";
import "@/modules/customers/components/customers.css";
import "@/modules/jobs/components/jobs.css";
import "@/modules/today/components/today.css";
import { pageBranch } from "@/core/branch/active";

/** The file a person asks for here is made after the answer; a long one needs the time (DL-5823). */
export const maxDuration = 300;

export const metadata: Metadata = {
  title: `${t("today.sheet.title")} · ${t("shell.product.name")}`,
};

/** The daily job sheet of one branch and one day (Phase 1 section 12). */
export default async function DailySheetPage({
  searchParams,
}: {
  searchParams: Promise<{ b?: string; d?: string }>;
}) {
  const me = await requireStaff("jobs.view_queue");
  const { b: fromAddress, d } = await searchParams;
  // The page's own ?b=, else the branch picked in the top bar (standard 6.1 section 9.2).
  const b = await pageBranch(fromAddress, me.branchIds);
  const db = await userClient();
  const [branchRows, settings] = await Promise.all([
    db.from("branches").select("id, name").eq("is_active", true).order("name"),
    loadSettings(db, me.tenantId),
  ]);
  const mine = new Set(me.jobBranchIds);
  const branches = ((branchRows.data ?? []) as Array<{ id: string; name: string }>).filter((x) =>
    mine.has(x.id),
  );
  const branchId = isUuid(b) && mine.has(b) ? b : branches[0]?.id;
  if (!branchId) return <p className="app-empty">{t("today.sheet.noBranch")}</p>;
  const sheet = await loadDailySheet(db, branchId, parseDay(d));
  if (!sheet) return <p className="app-empty">{t("today.sheet.failed")}</p>;
  return (
    <BranchFormats tenantId={me.tenantId} branchId={branchId}>
      <DailySheetScreen
        sheet={sheet}
        branches={branches}
        customerLabel={settings.labelSingular}
        canDownload={can(me, "insights.export_data")}
      />
    </BranchFormats>
  );
}
