import type { ReactNode } from "react";
import { requireStaff } from "@/core/auth/access";
import { CustomersProvider } from "@/modules/customers/components/CustomersProvider";
import { customersViewer } from "@/modules/customers/server/viewer";
import "@/modules/customers/components/customers.css";

export const dynamic = "force-dynamic";

export default async function CustomersLayout({ children }: { children: ReactNode }) {
  const me = await requireStaff("customers.view");
  return <CustomersProvider viewer={await customersViewer(me)}>{children}</CustomersProvider>;
}
