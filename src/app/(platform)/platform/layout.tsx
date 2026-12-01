import type { ReactNode } from "react";
import { requirePlatform } from "@/core/auth/access";
import { IdleWatcher } from "@/modules/access/ui/IdleWatcher";
import { PlatformShell } from "@/modules/access/ui/PlatformShell";
import { UserMenu } from "@/modules/access/ui/UserMenu";
import { PlatformNav } from "@/modules/platform/ui/PlatformNav";

export const dynamic = "force-dynamic";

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
