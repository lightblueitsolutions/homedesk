import "server-only";
import { cache } from "react";
import { userClient } from "./supabase";

export type CompanyStatus =
  "active" | "read_only" | "suspended" | "scheduled_for_removal" | "removed";

export interface CompanyPlan {
  status: CompanyStatus;
  paidUntil: string | null;
  planName: string | null;
  allowedBranches: number | null;
  /** Switchable modules (and the Appointments add-on) that are off for the company. */
  modulesOff: string[];
}

/**
 * The signed-in company's plan state (Phase 4 sections 6 and 7): for the menu, the read-only
 * banner and the setup wizard. The database decides it; this only reads it as the person, once in a
 * request.
 */
export const companyPlan = cache(async (): Promise<CompanyPlan | null> => {
  const db = await userClient();
  const { data, error } = await db.rpc("my_company_plan");
  if (error || !data) return null;
  return parseCompanyPlan(data);
});

export function parseCompanyPlan(data: unknown): CompanyPlan | null {
  if (!data || typeof data !== "object") return null;
  const d = data as Record<string, unknown>;
  const modules = (d.modules ?? {}) as Record<string, unknown>;
  return {
    status: (typeof d.status === "string" ? d.status : "active") as CompanyStatus,
    paidUntil: typeof d.paid_until === "string" ? d.paid_until : null,
    planName: typeof d.plan_name === "string" ? d.plan_name : null,
    allowedBranches: typeof d.allowed_branches === "number" ? d.allowed_branches : null,
    modulesOff: Object.keys(modules).filter((k) => modules[k] === false),
  };
}

/**
 * Whether a switchable module is on for the signed-in company (Phase 4 section 6.4, DL-1519):
 * screens leave out its parts when it is off. When the plan cannot be read the parts stay (the
 * database still refuses changes to the records of a module that is off).
 */
export async function moduleOn(module: string): Promise<boolean> {
  const plan = await companyPlan();
  return !plan?.modulesOff.includes(module);
}
