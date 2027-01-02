"use client";

// The parts around the order itself (DL-6240). The server draws each one with the page, so it is seen
// at once; its code comes right after the page's own, and never when the order does not have it.
import { laterPart } from "@/core/ui/later";
import "@/core/phone/phone.css";
import "@/modules/complaints/ui/complaints.css";
import "@/modules/locate/components/locate.css";
import "@/modules/next-steps/ui/next-steps.css";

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
export const BillPhotosPanel = laterPart(() =>
  import("@/modules/money/components/BillPhotosPanel").then((m) => m.BillPhotosPanel),
);
export const JobNotesPanel = laterPart(() =>
  import("@/modules/jobs/components/JobNotesPanel").then((m) => m.JobNotesPanel),
);
