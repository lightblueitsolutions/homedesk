"use client";

// The parts below the first one (DL-6240). The server draws each with the page, so it is seen at once;
// its code comes right after the page's own.
import { laterPart } from "@/core/ui/later";
import "@/modules/complaints/ui/complaints.css";
import "@/modules/next-steps/ui/next-steps.css";

export const NextStepPanel = laterPart(() =>
  import("@/modules/next-steps/ui/NextStepPanel").then((m) => m.NextStepPanel),
);
