import type { ReactNode } from "react";
import { requirePlatform } from "@/core/auth/access";
import { IdleWatcher } from "@/modules/access/ui/IdleWatcher";
import { PlatformShell } from "@/modules/access/ui/PlatformShell";
import { UserMenu } from "@/modules/access/ui/UserMenu";
import { PlatformNav } from "@/modules/platform/ui/PlatformNav";

// The console's pages show the shared loading screen while they read (loading.tsx beside this file,
// standard 6.1 §13.3 A16, DL-3621). Support is still sent away from the Super admin pages by the
// gatekeeper with a real redirect before anything renders (src/proxy.ts, DL-2830).
export const instant = false;

export default async function PlatformLayout({ children }: { children: ReactNode }) {
  const me = await requirePlatform();
  return (
    <PlatformShell
      nav={<PlatformNav role={me.platformRole} />}
      account={
        <>
          <UserMenu name={me.fullName} signInPath="/platform/sign-in" />
          <IdleWatcher idleMinutes={me.idleMinutes} signInPath="/platform/sign-in" />
        </>
      }
    >
      {children}
    </PlatformShell>
  );
}
