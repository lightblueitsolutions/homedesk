import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { BranchFormats } from "@/core/regional/BranchFormats";
import { isUuid } from "@/modules/field/model";
import { DispatchPanel } from "@/modules/field/components/DispatchPanel";
import { loadDispatchOptions } from "@/modules/field/server/data";
import { missingFields } from "@/modules/jobs/model";
import { loadSheet } from "@/modules/jobs/server/data";
import { loadMoneySettings } from "@/modules/money/server/data";
import type { JobPanel } from "@/modules/money/model";
import { overrideDriverLimit } from "../../../money/actions";
import { loadSmsOptions } from "@/modules/sms-options/server/data";
import { sendTrackingSms } from "@/modules/sms-options/server/actions";
import "@/modules/money/components/money.css";

export const metadata: Metadata = {
  title: `${t("field.dispatch.open")} · ${t("shell.product.name")}`,
};

/** Counts one staff map load for the company (Phase 1 section 8.4). */
async function countJobMap(): Promise<void> {
  "use server";
  const db = await userClient();
  await db.rpc("field_count_job_map");
}

/** The dispatch panel of one job. Needs "Dispatch" in the job's branch (checked again in the database). */
export default async function DispatchPage({ params }: { params: Promise<{ id: string }> }) {
  const me = await requireStaff("jobs.dispatch");
  const { id } = await params;
  if (!isUuid(id)) notFound();
  const db = await userClient();
  const [options, money, panel, smsOptions, sheet] = await Promise.all([
    loadDispatchOptions(db, id),
    loadMoneySettings(db, me.tenantId),
    db.rpc("money_job_panel", { p_job_id: id }),
    loadSmsOptions(db),
    loadSheet(db, id),
  ]);
  if (!options) notFound();
  // The money module fills driver_limit only for the Owner and the branch's managers; the
  // database checks the right again when the override is saved.
  const bill = (panel.data as JobPanel | null) ?? null;
  const driverLimit =
    bill?.can.override_driver_limit && bill.driver_limit
      ? { info: bill.driver_limit, currency: money.currency, action: overrideDriverLimit }
      : null;
  const dispatched = sheet?.stages.find((s) => s.tag === "dispatched");
  return (
    <BranchFormats tenantId={me.tenantId} branchId={sheet?.job.branch_id ?? null}>
      <DispatchPanel
        options={options}
        countMap={countJobMap}
        driverLimit={driverLimit}
        missing={sheet && dispatched ? missingFields(sheet, dispatched.id) : []}
        trackingSms={smsOptions.trackingBySms ? sendTrackingSms : null}
      />
    </BranchFormats>
  );
}
