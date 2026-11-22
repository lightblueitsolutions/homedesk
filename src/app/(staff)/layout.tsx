import type { ReactNode } from "react";
import { AppShell } from "@/core/shell/AppShell";
import { customerLabelVars, sampleCustomerLabel } from "@/modules/customers/lib/label";

// The menu uses the tenant's own customer word ("Patients" for a clinic). Until sign-in supplies
// the tenant settings, the neutral sample label is used.
export default function StaffLayout({ children }: { children: ReactNode }) {
  return <AppShell labelVars={customerLabelVars(sampleCustomerLabel)}>{children}</AppShell>;
}
