import type { ReactNode } from "react";
import { AppShell } from "@/core/shell/AppShell";

export default function StaffLayout({ children }: { children: ReactNode }) {
  return <AppShell>{children}</AppShell>;
}
