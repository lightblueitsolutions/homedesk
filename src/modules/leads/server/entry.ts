import "server-only";
import { can, type StaffAccess } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { dayIn, shiftDay } from "@/core/regional/days";
import { customersViewer } from "@/modules/customers/server/viewer";
import { loadContext, withEntryOptions } from "@/modules/jobs/server/data";

/**
 * What the First entry form needs when a lead or a follow-up call converts (the same as the jobs
 * module's own First entry page), or null when the person cannot record requests anywhere.
 */
export async function entryFormProps(me: StaffAccess) {
  const db = await userClient();
  const ctx = await loadContext(db, me.tenantId, me.jobBranchIds);
  if (!ctx.workspaces.length || !ctx.branches.length) return null;
  const today = dayIn(ctx.settings.timeZone);
  // The last day a request may be for.
  const lastDay = shiftDay(today, 14);
  return {
    branches: ctx.branches.filter((b) => ctx.workspaces.some((x) => x.branchIds.includes(b.id))),
    workspaces: await withEntryOptions(db, ctx.workspaces, can(me, "jobs.view_queue")),
    today,
    lastDay,
    viewer: await customersViewer(me),
  };
}
