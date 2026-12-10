import "server-only";
import { cache } from "react";
import { getRegionalSettings, getRegionCatalogue } from "@/core/regional/server";
import type { AddressCatalogue, AddressDefaults } from "./model";

/**
 * What every address form of a page needs (standard §12.5): the country and state lists and the
 * defaults a new address starts from: the branch's country and state (build step 7, through
 * getRegionalSettings), else the company's. Pass the result to <AddressSetupProvider>.
 */
export const getAddressSetup = cache(
  async (
    tenantId: string,
    branchId?: string | null,
  ): Promise<{ catalogue: AddressCatalogue; defaults: AddressDefaults }> => {
    const [catalogue, rs] = await Promise.all([
      getRegionCatalogue(),
      getRegionalSettings(tenantId, branchId),
    ]);
    return {
      catalogue,
      defaults: { countryCode: rs?.countryCode ?? "", stateCode: rs?.stateCode ?? "" },
    };
  },
);
