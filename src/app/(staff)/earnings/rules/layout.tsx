import type { ReactNode } from "react";
import { SettingsShell } from "@/modules/settings/server/frame";

/** This Settings screen keeps its address and sits in the Settings menu frame (standard 6.1 §8, DL-3301). */
export default function Layout({ children }: { children: ReactNode }) {
  return <SettingsShell>{children}</SettingsShell>;
}
