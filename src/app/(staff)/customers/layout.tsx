import type { ReactNode } from "react";
import { CustomersProvider } from "@/modules/customers/components/CustomersProvider";
import "@/modules/customers/components/customers.css";

// Development and preview builds use a neutral sample until the database client is connected;
// the live (production) site shows a notice instead of sample rows. Read on the server per request.
export const dynamic = "force-dynamic";

export default function CustomersLayout({ children }: { children: ReactNode }) {
  const devData = process.env.VERCEL_ENV !== "production";
  return <CustomersProvider devData={devData}>{children}</CustomersProvider>;
}
