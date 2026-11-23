import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { t } from "@/core/i18n";
import { can, requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { isUuid } from "@/modules/jobs/model";
import { loadSettings, loadSheet } from "@/modules/jobs/server/data";
import { JobSheetScreen } from "@/modules/jobs/components/JobSheetScreen";
import { loadPanel } from "@/modules/messaging/server/data";
import { MessagesPanel } from "@/modules/messaging/components/MessagesPanel";
import { openGoogleReview, openTemplate, sendRatingLink } from "@/modules/messaging/server/actions";
import { PaymentPanel } from "@/modules/money/components/PaymentPanel";
import { loadMoneySettings } from "@/modules/money/server/data";
import type { JobPanel } from "@/modules/money/model";
import "@/modules/money/components/money.css";
import { EarningsJobPanel } from "@/modules/earnings/components/EarningsJobPanel";
import type { JobEarnings } from "@/modules/earnings/model";
import "@/modules/earnings/components/earnings.css";
import { DriverPayJobCard } from "@/modules/driver-pay/components/DriverPayJobCard";
import type { JobDriverPay } from "@/modules/driver-pay/model";
import "@/modules/driver-pay/components/driver-pay.css";
import { overridePayout, recordTip } from "@/app/(staff)/earnings/driver-pay-actions";
import {
  cancelWithCategory,
  confirmLead,
  decideCancellation,
  decideVerification,
  fileLink,
  listCancelCategories,
  moveStage,
  setCustomValue,
  setJobMobile,
  abandonJobFile,
  prepareJobFile,
} from "../actions";
import {
  addInvoiceRow,
  correctInvoiceRow,
  correctPayment,
  markNoInvoice,
  overrideDriverLimit,
  recordPayment,
  setDeliveryFee,
  setInvoiceNumber,
} from "../../money/actions";
import { setJobShares } from "../../earnings/actions";
import { abandonOrderUpload, prepareOrderUpload, removeOrderFile } from "../order-uploads";
import { OrderUploadsPanel } from "@/modules/jobs/components/OrderUploadsPanel";
import type { OrderUploads } from "@/modules/jobs/order-uploads";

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
  const [sheet, settings, money, panel, messages, earned, uploads, categories, driverPay] =
    await Promise.all([
      loadSheet(db, id),
      loadSettings(db, me.tenantId),
      loadMoneySettings(db, me.tenantId),
      db.rpc("money_job_panel", { p_job_id: id }),
      loadPanel(db, id),
      db.rpc("earnings_job", { p_job_id: id }),
      db.rpc("order_uploads", { p_job_id: id }),
      listCancelCategories(),
      db.rpc("driver_pay_job", { p_job_id: id }),
    ]);
  if (!sheet) notFound();
  const bill = (panel.data as JobPanel | null) ?? null;
  const earnings = (earned.data as JobEarnings | null) ?? null;
  const pay = (driverPay.data as JobDriverPay | null) ?? null;
  return (
    <div className="app-stack">
      <JobSheetScreen
        sheet={sheet}
        serverTime={new Date().toISOString()}
        timeZone={settings.timeZone}
        created={Math.min(10, Math.max(0, Number(created) || 0))}
        categories={categories}
        can={{
          move: can(me, "jobs.move_stage"),
          cancel: can(me, "jobs.cancel"),
          approveCancel: can(me, "jobs.approve_cancellation"),
          verify: can(me, "jobs.approve_verification"),
          dispatch: can(me, "jobs.dispatch"),
        }}
        uploads={
          <OrderUploadsPanel
            jobId={id}
            data={(uploads.data as OrderUploads | null) ?? null}
            actions={{
              prepare: prepareOrderUpload,
              abandon: abandonOrderUpload,
              remove: removeOrderFile,
              fileLink,
            }}
          />
        }
        money={
          <>
            {bill ? (
              <PaymentPanel
                panel={bill}
                currency={money.currency}
                timeZone={money.timeZone}
                actions={{
                  addInvoiceRow,
                  correctInvoiceRow,
                  setInvoiceNumber,
                  markNoInvoice,
                  setDeliveryFee,
                  recordPayment,
                  correctPayment,
                  overrideDriverLimit,
                }}
              />
            ) : null}
            {earnings ? (
              <EarningsJobPanel
                // A fresh key after each save resets the share boxes to what the database now holds.
                key={JSON.stringify(earnings.shares?.team ?? [])}
                jobId={id}
                data={earnings}
                currency={money.currency}
                setShares={setJobShares}
              />
            ) : null}
            {pay ? (
              <DriverPayJobCard
                data={pay}
                currency={money.currency}
                actions={{ recordTip, override: overridePayout }}
              />
            ) : null}
          </>
        }
        actions={{
          confirm: confirmLead,
          move: moveStage,
          cancel: cancelWithCategory,
          decideCancel: decideCancellation,
          decideVerification,
          setMobile: setJobMobile,
          setValue: setCustomValue,
          prepareUpload: prepareJobFile,
          abandonUpload: abandonJobFile,
          fileLink,
        }}
      />
      {messages ? (
        <MessagesPanel
          jobId={id}
          panel={messages}
          timeZone={settings.timeZone}
          actions={{ openTemplate, sendRatingLink, openGoogleReview }}
        />
      ) : null}
    </div>
  );
}
