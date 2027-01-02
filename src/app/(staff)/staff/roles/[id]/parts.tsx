"use client";

// The parts below the first one (DL-6240). The server draws each with the page, so it is seen at once;
// its code comes right after the page's own.
import { laterPart } from "@/core/ui/later";
import "@/modules/access/ui/auth.css";

export const RoleTwoFactor = laterPart(() =>
  import("@/modules/access/ui/TwoFactorPanels").then((m) => m.RoleTwoFactor),
);
