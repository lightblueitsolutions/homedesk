import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { isUuid } from "@/modules/field/model";
import { FieldJobView } from "@/modules/field/components/FieldJobView";
import { loadFieldJob, loadFieldSettings, signFiles } from "@/modules/field/server/data";
import { uploadJobFile } from "@/app/(staff)/jobs/actions";

export const metadata: Metadata = {
  title: `${t("field.home.title")} · ${t("shell.product.name")}`,
};

/** One job on the field person's phone. The database refuses anyone not on the job's team. */
export default async function FieldJobPage({ params }: { params: Promise<{ id: string }> }) {
  const me = await requireStaff();
  const { id } = await params;
  if (!isUuid(id)) notFound();
  const db = await userClient();
  const [job, settings] = await Promise.all([
    loadFieldJob(db, id),
    loadFieldSettings(db, me.tenantId),
  ]);
  if (!job) notFound();
  const fileUrls = await signFiles(
    db,
    me.tenantId,
    job.files.map((f) => f.storage_path),
  );
  return (
    <FieldJobView
      job={job}
      serverTime={new Date().toISOString()}
      timeZone={settings.timeZone}
      countryCode={settings.countryCode}
      fileUrls={fileUrls}
      uploadProof={uploadJobFile}
    />
  );
}
