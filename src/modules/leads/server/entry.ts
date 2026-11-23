import "server-only";
import type { StaffAccess } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { customersViewer } from "@/modules/customers/server/viewer";
import { loadContext } from "@/modules/jobs/server/data";

/** "Today" in the company's time zone, as YYYY-MM-DD, plus the last day a request may be for. */
function companyDays(timeZone: string): { today: string; lastDay: string } {
  const fmt = new Intl.DateTimeFormat("en-CA", {
    timeZone,
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  });
  const today = fmt.format(new Date());
  const last = new Date(`${today}T12:00:00Z`);
  last.setUTCDate(last.getUTCDate() + 14);
  return { today, lastDay: last.toISOString().slice(0, 10) };
}

/**
 * What the First entry form needs when a lead or a follow-up call converts (the same as the jobs
 * module's own First entry page), or null when the person cannot record requests anywhere.
 */
export async function entryFormProps(me: StaffAccess) {
  const ctx = await loadContext(await userClient(), me.tenantId, me.branchIds);
  if (!ctx.workspaces.length || !ctx.branches.length) return null;
  const { today, lastDay } = companyDays(ctx.settings.timeZone);
  return {
    branches: ctx.branches.filter((b) => ctx.workspaces.some((x) => x.branchIds.includes(b.id))),
    workspaces: ctx.workspaces,
    today,
    lastDay,
    viewer: await customersViewer(me),
  };
}
