"use client";

import { createContext, useContext, useMemo, type ReactNode } from "react";
import { t } from "@/core/i18n";
import { createMemoryCustomersRepository, sampleCustomersStore } from "../data/memory";
import type { CustomersRepository } from "../data/repository";
import type { Viewer } from "../types";

interface Ctx {
  repo: CustomersRepository;
  viewer: Viewer;
}
const CustomersCtx = createContext<Ctx | null>(null);

/** The sample viewer: an Owner, label "Customer". Real viewers come from the sign-in module. */
export const sampleViewer: Viewer = {
  staffId: "s0000000-0000-4000-8000-000000000001",
  isOwner: true,
  permissions: {
    view: true,
    edit: true,
    removeFlag: true,
    changeMobile: true,
    merge: true,
    anonymise: true,
    import: true,
    manageSettings: true,
  },
  label: { singular: "Customer", plural: "Customers" },
  countryCode: "+91",
};

/**
 * Gives the customer screens their data door and the viewer. Until the sign-in module supplies a
 * real database client, development and preview builds use a neutral in-browser sample; the live
 * site shows a notice. To connect: pass `createSupabaseCustomersRepository(client, tenantId)` as
 * `repository` and the signed-in viewer as `viewer`.
 */
export function CustomersProvider({
  devData,
  repository,
  viewer,
  children,
}: {
  devData: boolean;
  repository?: CustomersRepository;
  viewer?: Viewer;
  children: ReactNode;
}) {
  const repo = useMemo(
    () => repository ?? (devData ? createMemoryCustomersRepository(sampleCustomersStore()) : null),
    [repository, devData],
  );
  const v = viewer ?? (devData ? sampleViewer : null);
  if (!repo || !v) return <p className="app-empty">{t("customers.unavailable")}</p>;
  return <CustomersCtx.Provider value={{ repo, viewer: v }}>{children}</CustomersCtx.Provider>;
}

export function useCustomers(): Ctx {
  const ctx = useContext(CustomersCtx);
  if (!ctx) throw new Error("CustomersProvider is missing.");
  return ctx;
}

/** Language text with the tenant's customer label filled in ({label}, {labelLower}, {plural}). */
export function useLabelled() {
  const { viewer } = useCustomers();
  return (key: string, vars: Record<string, string | number> = {}) =>
    t(key, {
      label: viewer.label.singular,
      labelLower: viewer.label.singular.toLowerCase(),
      plural: viewer.label.plural,
      pluralLower: viewer.label.plural.toLowerCase(),
      ...vars,
    });
}
