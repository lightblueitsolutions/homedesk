"use client";

// The parts below the first one (DL-6240). The server draws each with the page, so it is seen at once;
// its code comes right after the page's own.
import { laterPart } from "@/core/ui/later";
import "@/modules/access/ui/admin/admin.css";
import "@/modules/branch-hours/ui/branch-hours.css";
import "@/modules/field-extras/ui/field-extras.css";

export const BranchFormatPanel = laterPart(() =>
  import("@/modules/access/ui/admin/BranchFormatPanel").then((m) => m.BranchFormatPanel),
);
export const BranchHoursPanel = laterPart(() =>
  import("@/modules/branch-hours/ui/BranchHoursPanel").then((m) => m.BranchHoursPanel),
);
export const PincodePanel = laterPart(() =>
  import("@/modules/field-extras/ui/PincodePanel").then((m) => m.PincodePanel),
);
