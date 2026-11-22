import type { ReactNode } from "react";
import "@/modules/customers/components/customers.css";
import "@/modules/jobs/components/jobs.css";

export const dynamic = "force-dynamic";

export default function JobsLayout({ children }: { children: ReactNode }) {
  return children;
}
