import type { ReactNode } from "react";
import "@/modules/earnings/components/earnings.css";

export const dynamic = "force-dynamic";

export default function EarningsLayout({ children }: { children: ReactNode }) {
  return children;
}
