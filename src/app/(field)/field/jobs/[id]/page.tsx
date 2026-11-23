import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { isUuid } from "@/modules/field/model";
import { FieldJobView } from "@/modules/field/components/FieldJobView";
import { loadFieldJob, loadFieldSettings, signFiles } from "@/modules/field/server/data";
import { abandonJobFile, fileLink, prepareJobFile } from "@/app/(staff)/jobs/actions";
import {
  abandonOrderUpload,
  prepareOrderUpload,
  removeOrderFile,
} from "@/app/(staff)/jobs/order-uploads";
import { OrderUploadsPanel } from "@/modules/jobs/components/OrderUploadsPanel";
import type { OrderUploads } from "@/modules/jobs/order-uploads";
import "@/modules/jobs/components/jobs.css";

export const metadata: Metadata = {
  title: `${t("field.home.title")} · ${t("shell.product.name")}`,
};

/** One job on the field person's phone. The database refuses anyone not on the job's team. */
export default async function FieldJobPage({ params }: { params: Promise<{ id: string }> }) {
  const me = await requireStaff();
  const { id } = await params;
  if (!isUuid(id)) notFound();
  const db = await userClient();
  const [job, settings, uploads] = await Promise.all([
    loadFieldJob(db, id),
    loadFieldSettings(db, me.tenantId),
    db.rpc("order_uploads", { p_job_id: id }),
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
      prepareProof={prepareJobFile}
      abandonProof={abandonJobFile}
      uploads={
        <OrderUploadsPanel
          jobId={id}
          variant="phone"
          data={(uploads.data as OrderUploads | null) ?? null}
          actions={{
            prepare: prepareOrderUpload,
            abandon: abandonOrderUpload,
            remove: removeOrderFile,
            fileLink,
          }}
        />
      }
    />
  );
}
