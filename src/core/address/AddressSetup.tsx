"use client";

import { createContext, useContext, useMemo, type ReactNode } from "react";
import type { AddressCatalogue, AddressDefaults } from "./model";

interface AddressSetup {
  catalogue: AddressCatalogue;
  defaults: AddressDefaults;
}

const AddressSetupCtx = createContext<AddressSetup | null>(null);

export function AddressSetupProvider({
  catalogue,
  defaults,
  children,
}: AddressSetup & { children: ReactNode }) {
  const value = useMemo(() => ({ catalogue, defaults }), [catalogue, defaults]);
  return <AddressSetupCtx.Provider value={value}>{children}</AddressSetupCtx.Provider>;
}

const EMPTY_SETUP: AddressSetup = {
  catalogue: { countries: [], states: [] },
  defaults: { countryCode: "", stateCode: "" },
};

/** The lists and defaults of the page, or empty lists when none was given. */
export function useAddressSetup(): AddressSetup {
  return useContext(AddressSetupCtx) ?? EMPTY_SETUP;
}
