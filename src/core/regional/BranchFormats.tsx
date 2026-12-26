import type { ReactNode } from "react";
import { RegionalProvider } from "./RegionalProvider";
import { getRegionalSettings } from "./server";

/** For a page about one branch's record: everything inside prints in that branch's own formats. */
export async function BranchFormats({
  tenantId,
  branchId,
  children,
}: {
  tenantId: string;
  branchId: string | null;
  children: ReactNode;
}) {
  return (
    <RegionalProvider settings={await getRegionalSettings(tenantId, branchId)}>
      {children}
    </RegionalProvider>
  );
}
