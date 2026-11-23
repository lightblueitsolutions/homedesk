import type { ReactNode } from "react";
import "@/modules/money/components/money.css";

export const dynamic = "force-dynamic";

export default function MoneyLayout({ children }: { children: ReactNode }) {
  return children;
}
