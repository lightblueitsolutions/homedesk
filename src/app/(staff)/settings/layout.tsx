import type { ReactNode } from "react";
import { SettingsProvider } from "@/modules/settings/components/SettingsProvider";

export const dynamic = "force-dynamic";

export default function SettingsLayout({ children }: { children: ReactNode }) {
  return <SettingsProvider>{children}</SettingsProvider>;
}
