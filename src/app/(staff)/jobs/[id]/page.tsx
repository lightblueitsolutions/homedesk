import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { t } from "@/core/i18n";
import { can, requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { moduleOn } from "@/core/auth/company-plan";
import { AddressSetupProvider } from "@/core/address/AddressForm";
import { getAddressSetup } from "@/core/address/server";
import { BranchFormats } from "@/core/regional/BranchFormats";
import { dayIn } from "@/core/regional/days";
import { CustomersProvider } from "@/modules/customers/components/CustomersProvider";
import { customersViewer } from "@/modules/customers/server/viewer";
import { isUuid } from "@/modules/jobs/model";
import {
  loadExtras,
  loadSavedAddresses,
  loadSettings,
  loadSheet,
} from "@/modules/jobs/server/data";
import { JobSheetScreen } from "@/modules/jobs/components/JobSheetScreen";
import { loadPanel } from "@/modules/messaging/server/data";
import { MessagesPanel } from "@/modules/messaging/components/MessagesPanel";
import { openGoogleReview, openTemplate, sendRatingLink } from "@/modules/messaging/server/actions";
import { PaymentPanel } from "@/modules/money/components/PaymentPanel";
import { loadMoneySettings } from "@/modules/money/server/data";
import { oneBillOf, type BillPhotos, type JobPanel, type JobPayment } from "@/modules/money/model";
import { BillPhotosPanel } from "@/modules/money/components/BillPhotosPanel";
import {
  abandonBillPhoto,
  prepareBillPhoto,
  removeBillPhoto,
  sendBillPhotoCheck,
} from "@/app/(staff)/money/bill-photos";
import "@/modules/money/components/money.css";
import { EarningsJobPanel } from "@/modules/earnings/components/EarningsJobPanel";
import type { JobEarnings } from "@/modules/earnings/model";
import "@/modules/earnings/components/earnings.css";
import { DriverPayJobCard } from "@/modules/driver-pay/components/DriverPayJobCard";
import type { JobDriverPay } from "@/modules/driver-pay/model";
import "@/modules/driver-pay/components/driver-pay.css";
import { enterPayout, overridePayout, recordTip } from "@/app/(staff)/earnings/driver-pay-actions";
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
  updateJobRequest,
  abandonJobFile,
  prepareJobFile,
} from "../actions";
import {
  addInvoiceRow,
  completeAndCollect,
  correctInvoiceRow,
  correctPayment,
  markNoInvoice,
  overrideDriverLimit,
  recordPayment,
  setDeliveryFee,
  setInvoiceNumber,
  setPaymentChoice,
} from "../../money/actions";
import { correctTeam, setJobShares } from "../../earnings/actions";
import { abandonOrderUpload, prepareOrderUpload, removeOrderFile } from "../order-uploads";
import { addJobNote, removeJobFile, removeJobNote } from "../order-actions";
import { OrderUploadsPanel } from "@/modules/jobs/components/OrderUploadsPanel";
import { JobOffersCard } from "@/modules/delivery-offers/ui/JobOffersCard";
import { loadJobOffers } from "@/modules/delivery-offers/server/data";
import { decideCompensation, setUrgent } from "@/modules/delivery-offers/server/actions";
import { loadJobChecklist } from "@/modules/field-extras/server/data";
import {
  abandonChecklistPhoto,
  prepareChecklistPhoto,
  removeChecklistPhoto,
} from "@/modules/field-extras/server/actions";
import { PhotoChecklistPanel } from "@/modules/field-extras/ui/PhotoChecklistPanel";
import { loadPointsForJob } from "@/modules/loyalty/server/data";
import {
  advanceToPoints,
  givePointsBack,
  redeemPoints,
  sendPointsCode,
} from "@/modules/loyalty/server/actions";
import { PointsJobCard } from "@/modules/loyalty/ui/PointsJobCard";
import { loadVouchersForJob } from "@/modules/vouchers/server/data";
import { applyVoucher, removeVoucher } from "@/modules/vouchers/server/actions";
import { whatsAppDigits } from "@/core/phone";
import { VoucherJobCard } from "@/modules/vouchers/ui/VoucherJobCard";
import { loadMembershipsForJob } from "@/modules/memberships/server/data";
import { membershipVisit } from "@/modules/memberships/server/actions";
import { VisitJobCard } from "@/modules/memberships/ui/VisitJobCard";
import type { OrderUploads } from "@/modules/jobs/order-uploads";
import { loadSmsOptions } from "@/modules/sms-options/server/data";
import {
  cancelWithCode,
  sendCancelCode,
  sendRatingSms,
} from "@/modules/sms-options/server/actions";
import { ReferralJobCard } from "@/modules/referrals/components/ReferralJobCard";
import type { JobReferral } from "@/modules/referrals/model";
import { cancelReferral, findReferrer, recordReferral } from "../../referrals/actions";
import { Card } from "@/core/ui";
import { missedKinds, unlinkedFrom } from "@/modules/jobs/entry-extras";
import { JobSlotPanel } from "@/modules/booking/components/JobSlotPanel";
import { loadJobAppointment } from "@/modules/booking/server/data";
import { todayIn } from "@/modules/booking/model";
import { loadJobPanel } from "@/modules/complaints/server/data";
import { JobComplaintsPanel } from "@/modules/complaints/ui/JobComplaintsPanel";
import { createRedoVisit } from "@/modules/complaints/server/actions";
import { NextStepPanel } from "@/modules/next-steps/ui/NextStepPanel";
import { answerStep } from "@/modules/next-steps/server/actions";
import { loadNextSteps } from "@/modules/next-steps/server/data";
import { JobRecurringPanel } from "@/modules/recurring/ui/JobRecurringPanel";
import { JobLocationPanel } from "@/modules/locate/components/JobLocationPanel";
import { loadJobLocation } from "@/modules/locate/server/data";

export const metadata: Metadata = {
  title: `${t("jobs.sheet.title")} · ${t("shell.product.name")}`,
};

/** One job sheet. Row level security decides whether this person may see the job at all. */
export default async function JobSheetPage({
  params,
  searchParams,
}: {
  params: Promise<{ id: string }>;
  searchParams: Promise<{
    created?: string;
    payment?: string;
    referral?: string;
    urgent?: string;
    advance?: string;
    missed?: string;
    from?: string;
  }>;
}) {
  const me = await requireStaff();
  const { id } = await params;
  const {
    created,
    payment: paymentFlag,
    referral: referralFlag,
    urgent: urgentFlag,
    advance: advanceFlag,
    missed,
    from,
  } = await searchParams;
  if (!isUuid(id)) notFound();
  const db = await userClient();
  const [
    sheet,
    settings,
    money,
    panel,
    messages,
    earned,
    uploads,
    categories,
    driverPay,
    timing,
    referral,
    appointment,
    offers,
    checklist,
    points,
    complaintPanel,
    place,
    smsOptions,
    vouchers,
    visits,
    loyaltyOn,
    billPhotos,
    extras,
    recurringOn,
    nextSteps,
  ] = await Promise.all([
    loadSheet(db, id),
    loadSettings(db, me.tenantId),
    loadMoneySettings(db, me.tenantId),
    db.rpc("money_job_panel", { p_job_id: id }),
    loadPanel(db, id),
    db.rpc("earnings_job", { p_job_id: id }),
    db.rpc("order_uploads", { p_job_id: id }),
    listCancelCategories(),
    db.rpc("driver_pay_job", { p_job_id: id }),
    db.rpc("money_job_payment", { p_job_id: id }),
    db.rpc("referral_for_job", { p_job_id: id }),
    loadJobAppointment(db, id),
    loadJobOffers(db, id),
    loadJobChecklist(db, me.tenantId, id),
    loadPointsForJob(db, id),
    loadJobPanel(db, id),
    loadJobLocation(db, id),
    // What can go by SMS now (Phase 3 section 14): switches, credits, gateway, registered texts.
    loadSmsOptions(db),
    loadVouchersForJob(db, id),
    loadMembershipsForJob(db, id),
    moduleOn("loyalty"),
    db.rpc("money_bill_photos", { p_job_id: id }),
    loadExtras(db, id),
    moduleOn("recurring_orders"),
    loadNextSteps(db, { jobId: id }),
  ]);
  if (!sheet) notFound();
  const [addressSetup, viewer, addresses] = await Promise.all([
    getAddressSetup(me.tenantId),
    customersViewer(me),
    sheet.can_edit ? loadSavedAddresses(db, sheet) : [],
  ]);
  const bill = (panel.data as JobPanel | null) ?? null;
  const earnings = (earned.data as JobEarnings | null) ?? null;
  const pay = (driverPay.data as JobDriverPay | null) ?? null;
  const referred = (referral.data as JobReferral | null) ?? null;
  // How the order is paid (DL-850): the money is taken at the last step, in one save (DL-854).
  const payment = (timing.data as JobPayment | null) ?? null;
  const collect =
    bill && payment && payment.can_collect && bill.job_status === "open"
      ? { panel: bill, payment, currency: money.currency, action: completeAndCollect }
      : null;
  return (
    <BranchFormats tenantId={me.tenantId} branchId={sheet.job.branch_id}>
      <div className="app-stack">
        <NextStepPanel
          about={{ jobId: id }}
          data={nextSteps}
          actions={{ answer: answerStep, openMessage: openTemplate }}
        />
        <AddressSetupProvider {...addressSetup}>
          <CustomersProvider viewer={viewer}>
            <JobSheetScreen
              sheet={sheet}
              extras={extras}
              currency={money.currency}
              // The day is the company's own, as the database checks it.
              request={{
                today: dayIn(settings.timeZone),
                // With time slots off the Appointment card is gone: the day and time change here.
                hasSlot: Boolean(appointment?.slots_on && appointment.slot),
                addresses,
                save: updateJobRequest,
              }}
              serverTime={new Date().toISOString()}
              countryCode={settings.countryCode}
              created={Math.min(10, Math.max(0, Number(created) || 0))}
              missed={missedKinds(missed)}
              unlinked={unlinkedFrom(from)}
              categories={categories}
              collect={collect}
              codeCancel={
                smsOptions.cancelByCode
                  ? { sendCode: sendCancelCode, cancelWithCode, askManager: cancelWithCategory }
                  : null
              }
              can={{
                move: can(me, "jobs.move_stage"),
                cancel: can(me, "jobs.cancel"),
                // Approving stays with the own locations (DL-5924); the database decides again.
                approveCancel:
                  can(me, "jobs.approve_cancellation") &&
                  me.branchIds.includes(sheet.job.branch_id),
                verify: can(me, "jobs.approve_verification"),
                dispatch: can(me, "jobs.dispatch"),
              }}
              uploads={
                <>
                  {/* The customer's location point, changeable at any time (DL-1203). */}
                  {place?.hasAddress ? <JobLocationPanel data={place} /> : null}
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
                </>
              }
              checklist={
                <PhotoChecklistPanel
                  jobId={id}
                  data={checklist}
                  actions={{
                    prepare: prepareChecklistPhoto,
                    abandon: abandonChecklistPhoto,
                    remove: removeChecklistPhoto,
                  }}
                />
              }
              money={
                <>
                  {/* Loyalty and offers parts are left out when the Loyalty module is off (DL-1519). */}
                  {loyaltyOn && offers ? (
                    <JobOffersCard
                      data={offers}
                      currency={money.currency}
                      urgentNotSaved={urgentFlag === "not_saved"}
                      actions={{ setUrgent, decideCompensation }}
                    />
                  ) : null}
                  {bill ? (
                    <PaymentPanel
                      panel={bill}
                      currency={money.currency}
                      payment={payment}
                      choiceNotSaved={paymentFlag === "not_saved"}
                      advanceNotSaved={advanceFlag === "not_saved"}
                      freeDelivery={offers?.free_delivery ?? false}
                      actions={{
                        setPaymentChoice,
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
                  {loyaltyOn && vouchers ? (
                    <VoucherJobCard
                      // A fresh key after each save resets the form to what the database now holds.
                      key={JSON.stringify(vouchers)}
                      jobId={id}
                      data={vouchers}
                      currency={money.currency}
                      whatsApp={whatsAppDigits(sheet.customer?.mobile, settings.countryCode)}
                      actions={{ apply: applyVoucher, remove: removeVoucher }}
                    />
                  ) : null}
                  {loyaltyOn && visits ? (
                    <VisitJobCard
                      // A fresh key after each save resets the card to what the database now holds.
                      key={JSON.stringify(visits)}
                      jobId={id}
                      data={visits}
                      visit={membershipVisit}
                    />
                  ) : null}
                  {loyaltyOn && bill && points ? (
                    <PointsJobCard
                      // A fresh key after each save resets the form to what the database now holds.
                      key={JSON.stringify([bill.totals.balance_due, points])}
                      jobId={id}
                      data={points}
                      due={Number(bill.totals.balance_due)}
                      open={bill.job_status === "open"}
                      actions={{
                        sendCode: sendPointsCode,
                        redeem: redeemPoints,
                        giveBack: can(me, "money.make_correction") ? givePointsBack : null,
                        advance:
                          // Money or points: what goes back to a customer is for the office (DL-5708).
                          bill.can.refund &&
                          Number(bill.money_back) > 0 &&
                          bill.job_status === "cancelled"
                            ? advanceToPoints
                            : null,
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
                      correctTeam={correctTeam}
                    />
                  ) : null}
                  {referred ? (
                    <ReferralJobCard
                      countryCode={settings.countryCode}
                      jobId={id}
                      data={referred}
                      notSaved={referralFlag === "not_saved"}
                      actions={{
                        find: findReferrer,
                        record: recordReferral,
                        cancel: cancelReferral,
                      }}
                    />
                  ) : null}
                  {pay ? (
                    <DriverPayJobCard
                      data={pay}
                      currency={money.currency}
                      actions={{ recordTip, override: overridePayout, enter: enterPayout }}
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
                removeFile: removeJobFile,
                notes: { add: addJobNote, remove: removeJobNote },
              }}
            />
          </CustomersProvider>
        </AddressSetupProvider>
        {appointment?.slots_on ? (
          // Appointments add-on (Phase 3 section 9.2): the job's time slot.
          <Card title={t("booking.job.title")}>
            <JobSlotPanel
              jobId={id}
              initial={appointment}
              today={todayIn(settings.timeZone)}
              canChange={can(me, "jobs.create_first_entry") || can(me, "jobs.move_stage")}
            />
          </Card>
        ) : null}
        {messages ? (
          <MessagesPanel
            jobId={id}
            panel={messages}
            actions={{ openTemplate, sendRatingLink, openGoogleReview }}
            ratingSms={smsOptions.ratingBySms ? sendRatingSms : null}
          />
        ) : null}
        {complaintPanel ? (
          <JobComplaintsPanel data={complaintPanel} createRedo={createRedoVisit} />
        ) : null}
        {recurringOn ? (
          <JobRecurringPanel
            jobId={id}
            planId={sheet.job.recurring_plan_id ?? null}
            plannedOn={sheet.job.recurring_for_on ?? null}
            canRepeat={
              Boolean(sheet.job.completed_at && sheet.customer?.status === "active") &&
              can(me, "jobs.manage_recurring") &&
              me.branchIds.includes(sheet.job.branch_id)
            }
          />
        ) : null}
      </div>
    </BranchFormats>
  );
}
