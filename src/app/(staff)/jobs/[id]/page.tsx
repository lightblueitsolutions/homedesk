import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { t } from "@/core/i18n";
import { can, requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { isUuid } from "@/modules/jobs/model";
import { loadSettings, loadSheet } from "@/modules/jobs/server/data";
import { JobSheetScreen } from "@/modules/jobs/components/JobSheetScreen";
import {
  cancelJob,
  confirmLead,
  decideCancellation,
  decideVerification,
  fileLink,
  moveStage,
  setCustomValue,
  setJobMobile,
  uploadJobFile,
} from "../actions";

export const metadata: Metadata = {
  title: `${t("jobs.sheet.title")} · ${t("shell.product.name")}`,
};

/** One job sheet. Row level security decides whether this person may see the job at all. */
export default async function JobSheetPage({
  params,
  searchParams,
}: {
  params: Promise<{ id: string }>;
  searchParams: Promise<{ created?: string }>;
}) {
  const me = await requireStaff();
  const { id } = await params;
  const { created } = await searchParams;
  if (!isUuid(id)) notFound();
  const db = await userClient();
  const [sheet, settings] = await Promise.all([loadSheet(db, id), loadSettings(db, me.tenantId)]);
  if (!sheet) notFound();
  return (
    <JobSheetScreen
      sheet={sheet}
      serverTime={new Date().toISOString()}
      timeZone={settings.timeZone}
      created={Math.min(10, Math.max(0, Number(created) || 0))}
      can={{
        move: can(me, "jobs.move_stage"),
        cancel: can(me, "jobs.cancel"),
        approveCancel: can(me, "jobs.approve_cancellation"),
        verify: can(me, "jobs.approve_verification"),
        dispatch: can(me, "jobs.dispatch"),
      }}
      actions={{
        confirm: confirmLead,
        move: moveStage,
        cancel: cancelJob,
        decideCancel: decideCancellation,
        decideVerification,
        setMobile: setJobMobile,
        setValue: setCustomValue,
        upload: uploadJobFile,
        fileLink,
      }}
    />
  );
}
