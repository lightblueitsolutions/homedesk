"use client";

import { createContext, useContext } from "react";

/** What the filters of the list stand on, for what another module shows under it. */
export interface ListPlaceValue {
  branchId: string;
  workspaceId: string;
  search: string;
}

/** Null while a filter is chosen that only recurring orders themselves can answer to. */
export const ListPlace = createContext<ListPlaceValue | null>({
  branchId: "",
  workspaceId: "",
  search: "",
});
export const useListPlace = () => useContext(ListPlace);
