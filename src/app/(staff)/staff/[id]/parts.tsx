"use client";

// The parts below the first one (DL-6240). The server draws each with the page, so it is seen at once;
// its code comes right after the page's own.
import { laterPart } from "@/core/ui/later";
import "@/modules/access/ui/auth.css";
import "@/modules/access/ui/sessions.css";
import "@/modules/field-extras/ui/field-extras.css";

export const StaffTwoFactor = laterPart(() =>
  import("@/modules/access/ui/TwoFactorPanels").then((m) => m.StaffTwoFactor),
);
export const StaffPhotoPanel = laterPart(() =>
  import("@/modules/field-extras/ui/StaffPhotoPanel").then((m) => m.StaffPhotoPanel),
);
export const SessionList = laterPart(() =>
  import("@/modules/access/ui/SessionList").then((m) => m.SessionList),
);
