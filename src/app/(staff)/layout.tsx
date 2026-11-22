import type { ReactNode } from "react";
import { AppShell } from "@/core/shell/AppShell";
import { requireStaff } from "@/core/auth/access";
import { IdleWatcher } from "@/modules/access/ui/IdleWatcher";
import { UserMenu } from "@/modules/access/ui/UserMenu";
import { customerLabelVars, sampleCustomerLabel } from "@/modules/customers/lib/label";

export const dynamic = "force-dynamic";

// The menu uses the tenant's own customer word ("Patients" for a clinic). Until sign-in supplies
// the tenant settings, the neutral sample label is used.
export default async function StaffLayout({ children }: { children: ReactNode }) {
  const me = await requireStaff();
  return (
    <AppShell
      labelVars={customerLabelVars(sampleCustomerLabel)}
      account={
        <>
          <UserMenu name={me.fullName} profileHref="/me" signInPath="/sign-in" />
          <IdleWatcher idleMinutes={me.idleMinutes} signInPath="/sign-in" />
        </>
      }
    >
      {children}
    </AppShell>
  );
}
