import type { ReactNode } from "react";
import { SettingsProvider } from "@/modules/settings/components/SettingsProvider";
import { BackToSettings } from "@/modules/settings/components/SettingsHome";

export const dynamic = "force-dynamic";

export default function SettingsLayout({ children }: { children: ReactNode }) {
  return (
    <SettingsProvider>
      <BackToSettings />
      {children}
    </SettingsProvider>
  );
}
