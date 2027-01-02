"use client";

// The parts around the order itself (DL-6240). The server draws each one with the page, so it is seen
// at once; its code comes right after the page's own, and never when the order does not have it.
import { laterPart } from "@/core/ui/later";
import "@/core/phone/phone.css";
import "@/modules/booking/components/booking.css";
import "@/modules/complaints/ui/complaints.css";
import "@/modules/delivery-offers/ui/delivery-offers.css";
import "@/modules/field-extras/ui/field-extras.css";
import "@/modules/locate/components/locate.css";
import "@/modules/loyalty/ui/loyalty.css";
import "@/modules/memberships/ui/memberships.css";
import "@/modules/messaging/components/messaging.css";
import "@/modules/next-steps/ui/next-steps.css";
import "@/modules/referrals/components/referrals.css";
import "@/modules/sms-options/ui/sms-options.css";
import "@/modules/vouchers/ui/vouchers.css";

export const NextStepPanel = laterPart(() =>
  import("@/modules/next-steps/ui/NextStepPanel").then((m) => m.NextStepPanel),
);
export const JobLocationPanel = laterPart(() =>
  import("@/modules/locate/components/JobLocationPanel").then((m) => m.JobLocationPanel),
);
export const OrderUploadsPanel = laterPart(() =>
  import("@/modules/jobs/components/OrderUploadsPanel").then((m) => m.OrderUploadsPanel),
);
export const PhotoChecklistPanel = laterPart(() =>
  import("@/modules/field-extras/ui/PhotoChecklistPanel").then((m) => m.PhotoChecklistPanel),
);
export const JobOffersCard = laterPart(() =>
  import("@/modules/delivery-offers/ui/JobOffersCard").then((m) => m.JobOffersCard),
);
export const BillPhotosPanel = laterPart(() =>
  import("@/modules/money/components/BillPhotosPanel").then((m) => m.BillPhotosPanel),
);
export const VoucherJobCard = laterPart(() =>
  import("@/modules/vouchers/ui/VoucherJobCard").then((m) => m.VoucherJobCard),
);
export const VisitJobCard = laterPart(() =>
  import("@/modules/memberships/ui/VisitJobCard").then((m) => m.VisitJobCard),
);
export const PointsJobCard = laterPart(() =>
  import("@/modules/loyalty/ui/PointsJobCard").then((m) => m.PointsJobCard),
);
export const EarningsJobPanel = laterPart(() =>
  import("@/modules/earnings/components/EarningsJobPanel").then((m) => m.EarningsJobPanel),
);
export const ReferralJobCard = laterPart(() =>
  import("@/modules/referrals/components/ReferralJobCard").then((m) => m.ReferralJobCard),
);
export const DriverPayJobCard = laterPart(() =>
  import("@/modules/driver-pay/components/DriverPayJobCard").then((m) => m.DriverPayJobCard),
);
export const JobSlotPanel = laterPart(() =>
  import("@/modules/booking/components/JobSlotPanel").then((m) => m.JobSlotPanel),
);
export const MessagesPanel = laterPart(() =>
  import("@/modules/messaging/components/MessagesPanel").then((m) => m.MessagesPanel),
);
export const JobComplaintsPanel = laterPart(() =>
  import("@/modules/complaints/ui/JobComplaintsPanel").then((m) => m.JobComplaintsPanel),
);
export const JobRecurringPanel = laterPart(() =>
  import("@/modules/recurring/ui/JobRecurringPanel").then((m) => m.JobRecurringPanel),
);
export const PaymentPanel = laterPart(() =>
  import("@/modules/money/components/PaymentPanel").then((m) => m.PaymentPanel),
);
