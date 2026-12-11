import type { ReactNode } from "react";
import { requirePlatform } from "@/core/auth/access";
import { IdleWatcher } from "@/modules/access/ui/IdleWatcher";
import { PlatformShell } from "@/modules/access/ui/PlatformShell";
import { UserMenu } from "@/modules/access/ui/UserMenu";
import { PlatformNav } from "@/modules/platform/ui/PlatformNav";

// The platform console has no loading screen: it is used by a few people. Support is sent away from
// the Super admin pages by the gatekeeper with a real redirect (src/proxy.ts, DL-2830).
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
