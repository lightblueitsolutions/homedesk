import type { ReactNode } from "react";
import { SettingsProvider } from "@/modules/settings/components/SettingsProvider";
import { SettingsShell } from "@/modules/settings/server/frame";

/** Every Settings screen sits in the Settings menu frame (standard 6.1 §8, DL-3301). */
export default function SettingsLayout({ children }: { children: ReactNode }) {
  return (
    <SettingsProvider>
      <SettingsShell>{children}</SettingsShell>
    </SettingsProvider>
  );
}
