import type { ReactNode } from "react";
import { SettingsProvider } from "@/modules/settings/components/SettingsProvider";

// Development and preview builds use a neutral sample until the database client is connected;
// the live (production) site shows a notice instead of sample rows. Read on the server per request.
export const dynamic = "force-dynamic";

export default function SettingsLayout({ children }: { children: ReactNode }) {
  const devData = process.env.VERCEL_ENV !== "production";
  return <SettingsProvider devData={devData}>{children}</SettingsProvider>;
}
