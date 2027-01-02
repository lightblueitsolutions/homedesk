"use client";
import { laterPart } from "@/core/ui/later";

/** The card of the banner: its code comes only when there is an announcement to read (DL-6240). */
export const AnnouncementCardLater = laterPart(() =>
  import("./AnnouncementList").then((m) => m.AnnouncementCard),
);
