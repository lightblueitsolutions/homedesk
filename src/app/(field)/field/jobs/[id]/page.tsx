import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { BranchFormats } from "@/core/regional/BranchFormats";
import { isUuid } from "@/modules/field/model";
import { FieldJobView } from "@/modules/field/components/FieldJobView";
import { loadFieldJob, loadFieldSettings, signFiles } from "@/modules/field/server/data";
import {
  abandonJobFile,
  fileLink,
  prepareJobFile,
  setCustomValue,
} from "@/app/(staff)/jobs/actions";
import {
  abandonOrderUpload,
  prepareOrderUpload,
  removeOrderFile,
} from "@/app/(staff)/jobs/order-uploads";
import { loadExtras, loadSheet } from "@/modules/jobs/server/data";
import { OrderUploadsPanel } from "@/modules/jobs/components/OrderUploadsPanel";
import { addJobNote, removeJobNote } from "@/app/(staff)/jobs/order-actions";
import { JobNotesPanel } from "@/modules/jobs/components/JobNotesPanel";
import { loadJobChecklist } from "@/modules/field-extras/server/data";
import {
  abandonChecklistPhoto,
  prepareChecklistPhoto,
  removeChecklistPhoto,
} from "@/modules/field-extras/server/actions";
import { PhotoChecklistPanel } from "@/modules/field-extras/ui/PhotoChecklistPanel";
import "@/modules/field-extras/ui/field-extras.css";
import type { OrderUploads } from "@/modules/jobs/order-uploads";
import { JobLocationPanel } from "@/modules/locate/components/JobLocationPanel";
import { loadJobLocation } from "@/modules/locate/server/data";
import "@/modules/customers/components/customers.css";
import "@/modules/jobs/components/jobs.css";
import "@/modules/money/components/money.css";
import { loadMoneySettings } from "@/modules/money/server/data";
import { oneBillOf, type BillPhotos, type JobPanel, type JobPayment } from "@/modules/money/model";
import { BillPhotosPanel } from "@/modules/money/components/BillPhotosPanel";
import {
  abandonBillPhoto,
  prepareBillPhoto,
  removeBillPhoto,
  sendBillPhotoCheck,
} from "@/app/(staff)/money/bill-photos";
import { NextStepPanel } from "@/modules/next-steps/ui/NextStepPanel";
import { answerStep } from "@/modules/next-steps/server/actions";
import { loadNextSteps } from "@/modules/next-steps/server/data";
import { completeAndCollect } from "@/app/(staff)/money/actions";

export const metadata: Metadata = {
  title: `${t("field.home.title")} · ${t("shell.product.name")}`,
};

/** One job on the field person's phone. The database refuses anyone not on the job's team. */
export default async function FieldJobPage({ params }: { params: Promise<{ id: string }> }) {
  const me = await requireStaff();
  const { id } = await params;
  if (!isUuid(id)) notFound();
  const db = await userClient();
  const [
    job,
    settings,
    uploads,
    money,
    panel,
    timing,
    checklist,
    place,
    sheet,
    billPhotos,
    extras,
    nextSteps,
  ] = await Promise.all([
    loadFieldJob(db, id),
    loadFieldSettings(db, me.tenantId),
    db.rpc("order_uploads", { p_job_id: id }),
    loadMoneySettings(db, me.tenantId),
    db.rpc("money_job_panel", { p_job_id: id }),
    db.rpc("money_job_payment", { p_job_id: id }),
    loadJobChecklist(db, me.tenantId, id),
    loadJobLocation(db, id),
    loadSheet(db, id),
    db.rpc("money_bill_photos", { p_job_id: id }),
    loadExtras(db, id, false),
    loadNextSteps(db, { jobId: id }),
  ]);
  if (!job) notFound();
  // Pay on delivery (DL-856): the person completing takes the money in the same save.
  const bill = (panel.data as JobPanel | null) ?? null;
  const payment = (timing.data as JobPayment | null) ?? null;
  const collect =
    bill && payment && payment.can_collect && bill.job_status === "open"
      ? { panel: bill, payment, currency: money.currency, action: completeAndCollect }
      : null;
  const fileUrls = await signFiles(
    db,
    me.tenantId,
    job.files.map((f) => f.storage_path),
  );
  return (
    <BranchFormats tenantId={me.tenantId} branchId={sheet?.job.branch_id ?? null}>
      <NextStepPanel
        about={{ jobId: id }}
        data={nextSteps}
        variant="phone"
        actions={{ answer: answerStep, openMessage: null }}
      />
      <FieldJobView
        job={job}
        serverTime={new Date().toISOString()}
        countryCode={settings.countryCode}
        fileUrls={fileUrls}
        extras={extras}
        prepareProof={prepareJobFile}
        abandonProof={abandonJobFile}
        collect={collect}
        // When the bill could not be read the way to it stays: the sheet itself says what is wrong.
        money={{
          bill: bill !== null || Boolean(panel.error),
          tip: bill?.can.record ?? Boolean(panel.error),
        }}
        details={
          sheet
            ? {
                // Only what the boxes need: the rest of the sheet stays on the server.
                sheet: {
                  stages: sheet.stages,
                  fields: sheet.fields.filter((f) => f.required_before_stage_id),
                  can_edit: sheet.can_edit,
                },
                setValue: setCustomValue,
                prepareUpload: prepareJobFile,
              }
            : null
        }
        notes={
          extras ? (
            <JobNotesPanel
              jobId={id}
              variant="phone"
              notes={extras.notes}
              actions={{ add: addJobNote, remove: removeJobNote }}
            />
          ) : null
        }
        checklist={
          <PhotoChecklistPanel
            jobId={id}
            variant="phone"
            data={checklist}
            actions={{
              prepare: prepareChecklistPhoto,
              abandon: abandonChecklistPhoto,
              remove: removeChecklistPhoto,
            }}
          />
        }
        uploads={
          <>
            {/* The customer's point with coordinates and Open in Maps (DL-1205). */}
            {place?.hasAddress ? <JobLocationPanel data={place} variant="phone" /> : null}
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
            {bill ? (
              <BillPhotosPanel
                jobId={id}
                data={(billPhotos.data as BillPhotos | null) ?? null}
                bill={oneBillOf(bill)}
                currency={money.currency}
                actions={{
                  prepare: prepareBillPhoto,
                  abandon: abandonBillPhoto,
                  remove: removeBillPhoto,
                  sendCheck: sendBillPhotoCheck,
                  fileLink,
                }}
              />
            ) : null}
          </>
        }
      />
    </BranchFormats>
  );
}
