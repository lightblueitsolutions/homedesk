"use client";
import type { WithKey } from "@/core/idempotency/keyed";

import { createContext, useContext, useMemo, type ReactNode } from "react";
import { t } from "@/core/i18n";
import { createHttpCustomersRepository } from "../data/http";
import type { CustomersRepository } from "../data/repository";
import type { Viewer } from "../types";
import { customerLabelVars, sampleCustomerLabel } from "../lib/label";
import type { SmsOptionResult } from "@/modules/sms-options/model";

/**
 * Change of mobile through the SMS options door (Phase 3 section 14): a code to the new number while
 * the company needs one. Given by the server; without it (tests) the repository's change is used.
 */
export interface MobileCodeActions {
  change: WithKey<
    (input: {
      customerId: string;
      newMobile: string;
      reason: string;
      otpId?: string;
      code?: string;
    }) => Promise<SmsOptionResult<{ changed: boolean; with_code: boolean }>>
  >;
  sendCode: (input: {
    customerId: string;
    newMobile: string;
    requestKey: string;
  }) => Promise<SmsOptionResult<{ otpId: string | null }>>;
}

interface Ctx {
  repo: CustomersRepository;
  viewer: Viewer;
  mobileCode?: MobileCodeActions;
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
  label: sampleCustomerLabel,
  countryCode: "+91",
};

/**
 * Gives the customer screens their data door and the viewer. The door is the signed-in person's
 * own session, through /api/customers, so the database rules decide what is read and changed. The
 * viewer comes from the server (permissions, the company's customer word). Tests pass a stand-in
 * repository (the in-memory sample).
 */
export function CustomersProvider({
  repository,
  viewer,
  mobileCode,
  children,
}: {
  repository?: CustomersRepository;
  viewer: Viewer;
  mobileCode?: MobileCodeActions;
  children: ReactNode;
}) {
  const repo = useMemo(() => repository ?? createHttpCustomersRepository(), [repository]);
  return (
    <CustomersCtx.Provider value={{ repo, viewer, mobileCode }}>{children}</CustomersCtx.Provider>
  );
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
    t(key, { ...customerLabelVars(viewer.label), ...vars });
}
