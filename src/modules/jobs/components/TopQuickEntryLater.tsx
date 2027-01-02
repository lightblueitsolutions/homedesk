"use client";
import { laterPart } from "@/core/ui/later";
import "./top-quick.css";

/** The Quick Entry buttons: their code comes only for a person who has any (DL-6240). */
export const TopQuickEntryLater = laterPart(() =>
  import("./TopQuickEntry").then((m) => m.TopQuickEntry),
);
