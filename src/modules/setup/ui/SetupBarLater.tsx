"use client";
import { laterPart } from "@/core/ui/later";
import "./setup.css";

/** The set-up bar: its code comes only for a company that is still being set up (DL-6240). */
export const SetupBarLater = laterPart(() => import("./SetupBar").then((m) => m.SetupBar));
