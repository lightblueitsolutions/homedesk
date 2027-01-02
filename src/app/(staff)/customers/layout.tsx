import { Suspense, type ReactNode } from "react";
import { redirect } from "next/navigation";
import { PageLoading } from "@/core/ui/PageLoading";
import { requireStaff } from "@/core/auth/access";
import { AddressSetupProvider } from "@/core/address/AddressSetup";
import { getAddressSetup } from "@/core/address/server";
import { CustomersProvider } from "@/modules/customers/components/CustomersProvider";
import { mayOpenCustomersArea } from "@/modules/customers/lib/area";
import { customersViewer } from "@/modules/customers/server/viewer";
import { changeMobile, sendMobileCode } from "@/modules/sms-options/server/actions";
import "@/modules/customers/components/customers.css";

async function CustomersFrame({ children }: { children: ReactNode }) {
  const me = await requireStaff();
  if (!mayOpenCustomersArea(me)) redirect("/");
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

/**
 * The frame reads who is signed in, so it waits inside Suspense: the loading screen shows at once
 * and the real frame replaces it (slow-clicks audit, December 2026).
 */
export default function CustomersLayout({ children }: { children: ReactNode }) {
  return (
    <Suspense fallback={<PageLoading />}>
      <CustomersFrame>{children}</CustomersFrame>
    </Suspense>
  );
}
