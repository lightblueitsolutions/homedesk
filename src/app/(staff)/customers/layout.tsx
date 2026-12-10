import type { ReactNode } from "react";
import { requireStaff } from "@/core/auth/access";
import { AddressSetupProvider } from "@/core/address/AddressForm";
import { getAddressSetup } from "@/core/address/server";
import { CustomersProvider } from "@/modules/customers/components/CustomersProvider";
import { customersViewer } from "@/modules/customers/server/viewer";
import { changeMobile, sendMobileCode } from "@/modules/sms-options/server/actions";
import "@/modules/customers/components/customers.css";

export const dynamic = "force-dynamic";

export default async function CustomersLayout({ children }: { children: ReactNode }) {
  const me = await requireStaff("customers.view");
  return (
    <CustomersProvider
      viewer={await customersViewer(me)}
      mobileCode={{ change: changeMobile, sendCode: sendMobileCode }}
    >
      <AddressSetupProvider {...await getAddressSetup(me.tenantId)}>
        {children}
      </AddressSetupProvider>
    </CustomersProvider>
  );
}
