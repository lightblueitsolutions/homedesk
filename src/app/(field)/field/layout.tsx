import type { ReactNode } from "react";
import { FieldShell } from "@/core/shell/FieldShell";
import { requireStaff } from "@/core/auth/access";
import { IdleWatcher } from "@/modules/access/ui/IdleWatcher";
import { UserMenu } from "@/modules/access/ui/UserMenu";

export const dynamic = "force-dynamic";

export default async function FieldLayout({ children }: { children: ReactNode }) {
  const me = await requireStaff();
  return (
    <FieldShell
      account={
        <>
          <UserMenu name={me.fullName} profileHref="/me" signInPath="/sign-in" />
          <IdleWatcher idleMinutes={me.idleMinutes} signInPath="/sign-in" />
        </>
      }
    >
      {children}
    </FieldShell>
  );
}
