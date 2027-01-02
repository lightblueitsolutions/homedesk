"use client";

// The cards below the customer (DL-6240). The server draws each one that this company uses, so it is
// seen at once; its code comes right after the page's own, and never for a card that is not there.
import { laterPart } from "@/core/ui/later";
import "@/modules/complaints/ui/complaints.css";
import "@/modules/delivery-offers/ui/delivery-offers.css";
import "@/modules/loyalty/ui/loyalty.css";
import "@/modules/memberships/ui/memberships.css";
import "@/modules/recurring/ui/recurring.css";
import "@/modules/vouchers/ui/vouchers.css";

export const CustomerRecurringCard = laterPart(() =>
  import("@/modules/recurring/ui/CustomerRecurringCard").then((m) => m.CustomerRecurringCard),
);
export const PayLaterCard = laterPart(() =>
  import("@/modules/money/components/PayLater").then((m) => m.PayLaterCard),
);
export const FreeDeliveryCard = laterPart(() =>
  import("@/modules/delivery-offers/ui/FreeDeliveryCard").then((m) => m.FreeDeliveryCard),
);
export const PointsCard = laterPart(() =>
  import("@/modules/loyalty/ui/PointsCard").then((m) => m.PointsCard),
);
export const GiftsCard = laterPart(() =>
  import("@/modules/vouchers/ui/Gifts").then((m) => m.GiftsCard),
);
export const VipCard = laterPart(() => import("@/modules/vouchers/ui/Vip").then((m) => m.VipCard));
export const MembershipsCard = laterPart(() =>
  import("@/modules/memberships/ui/MembershipsCard").then((m) => m.MembershipsCard),
);
