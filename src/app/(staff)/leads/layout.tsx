import type { ReactNode } from "react";
// Leads screens reuse the customers Segmented and Field parts, so they need its stylesheet too.
import "@/modules/customers/components/customers.css";

export default function Layout({ children }: { children: ReactNode }) {
  return children;
}
