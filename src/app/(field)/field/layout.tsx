import type { ReactNode } from "react";
import { FieldShell } from "@/core/shell/FieldShell";

export default function FieldLayout({ children }: { children: ReactNode }) {
  return <FieldShell>{children}</FieldShell>;
}
