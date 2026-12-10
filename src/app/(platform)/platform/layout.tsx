import { Suspense, type ReactNode } from "react";
import { ShellLoading } from "@/core/ui/PageLoading";
import { requirePlatform } from "@/core/auth/access";
import { IdleWatcher } from "@/modules/access/ui/IdleWatcher";
import { PlatformShell } from "@/modules/access/ui/PlatformShell";
import { UserMenu } from "@/modules/access/ui/UserMenu";
import { PlatformNav } from "@/modules/platform/ui/PlatformNav";

async function PlatformFrame({ children }: { children: ReactNode }) {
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

/**
 * The frame reads who is signed in, so it waits inside Suspense: the loading screen shows at once
 * and the real frame replaces it (slow-clicks audit, December 2026).
 */
export default function PlatformLayout({ children }: { children: ReactNode }) {
  return (
    <Suspense fallback={<ShellLoading />}>
      <PlatformFrame>{children}</PlatformFrame>
    </Suspense>
  );
}
