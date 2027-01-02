import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import { can, type StaffAccess } from "@/core/auth/access";
import { loadContext } from "@/modules/jobs/server/data";
import { loadMine } from "@/modules/announcements/server/data";
import type { Board as WorkspaceBoard } from "@/modules/jobs/model";
import {
  NO_PANELS,
  isHomeJobDelayed,
  overdueMs,
  shiftDay,
  zonedDayStart,
  type HomeJob,
  type HomeLead,
  type HomePanels,
  type HomeWorkspace,
  type TodayBoard,
} from "../model";

// The home page panels of the approved prototype (DL-2140). Every read here already exists and
// runs as the signed-in person, so the database decides each row: the workspace boards behind
// jobs.view_queue (the workspace home's own permission and read), the announcements addressed to
// the person, and order counts from the jobs table under its row rules. No new permission, no new
// database function and no money read: the cash tile reuses the Today board's own cash figures.

/** At most this many workspace boards are read for the home page at once. */
const MAX_WORKSPACES = 12;
/** Eight days, so today can be set beside the same weekday last week. */
const ORDER_DAYS = 8;

/** The panels that do not need the Today board's answer, already being read. */
export interface StartedPanels {
  branchId: string | null;
  boards: ReturnType<typeof loadBoards>;
  announcements: Promise<HomePanels["announcements"]>;
}

/**
 * Starts the workspace boards and the announcements beside the Today board instead of after it
 * (DL-5746). Neither promise ever fails: a read that goes wrong gives null, as before.
 */
export function startHomePanels(
  db: SupabaseClient,
  me: StaffAccess,
  branchId: string | null,
): StartedPanels {
  return {
    branchId,
    boards: can(me, "jobs.view_queue")
      ? loadBoards(db, me, branchId).catch(() => null)
      : Promise.resolve(null),
    announcements: loadMine(db)
      .then((list) =>
        list
          .filter((a) => a.isShowing)
          .sort((a, b) => b.showFrom.localeCompare(a.showFrom))
          .slice(0, 3)
          .map((a) => ({ id: a.id, title: a.title, showFrom: a.showFrom, isRead: !!a.readAt })),
      )
      .catch(() => null),
  };
}

export async function loadHomePanels(
  db: SupabaseClient,
  me: StaffAccess,
  branchId: string | null,
  board: TodayBoard,
  /** The last answer's day counts: on a live refresh only today is counted again. */
  known: HomePanels["orders"] = null,
  /** What the page already started, used only when it was asked for the same location. */
  started: StartedPanels | null = null,
): Promise<HomePanels> {
  const now = started?.branchId === branchId ? started : startHomePanels(db, me, branchId);
  const [boards, orders, announcements] = await Promise.all([
    now.boards,
    board.can.stages
      ? loadOrderDays(db, me.tenantId, branchId, board, known)
      : Promise.resolve(null),
    now.announcements,
  ]);
  if (!boards) return { ...NO_PANELS, orders, announcements };
  return { ...boards, orders, announcements };
}

async function loadBoards(
  db: SupabaseClient,
  me: StaffAccess,
  branchId: string | null,
): Promise<Pick<
  HomePanels,
  "workspaces" | "leads" | "delayed" | "autoCancelAt" | "countryCode"
> | null> {
  const ctx = await loadContext(db, me.tenantId, me.jobBranchIds).catch(() => null);
  if (!ctx) return null;
  const list = ctx.workspaces
    .filter((w) => !branchId || w.branchIds.includes(branchId))
    .slice(0, MAX_WORKSPACES);
  const read = await Promise.all(
    list.map(async (w) => {
      const { data, error } = await db.rpc("workspace_board", {
        p_workspace_id: w.id,
        p_branch_id: branchId,
      });
      return error || !data ? null : { w, board: data as WorkspaceBoard };
    }),
  );
  const nowMs = Date.now();
  const workspaces: HomeWorkspace[] = [];
  const leads: HomeLead[] = [];
  const delayed: HomeJob[] = [];
  for (const r of read) {
    if (!r) continue;
    const stageName = new Map(r.board.stages.map((s) => [s.id, s.name]));
    let open = 0;
    let late = 0;
    for (const j of r.board.jobs) {
      if (j.is_pending_lead) {
        leads.push({ job: j, workspace_id: r.w.id, workspace_name: r.w.name });
        continue;
      }
      open += 1;
      const row: HomeJob = {
        id: j.id,
        job_number: j.job_number,
        workspace_id: r.w.id,
        workspace_name: r.w.name,
        stage_name: (j.stage_id && stageName.get(j.stage_id)) || "",
        customer_name: j.customer_name,
        is_number_pending: j.is_number_pending,
        is_pending_lead: false,
        entered_at: j.entered_at,
        delay_started_at: j.delay_started_at ?? null,
        delay_limit_minutes: j.delay_limit_minutes ?? null,
      };
      if (isHomeJobDelayed(row, nowMs)) {
        late += 1;
        delayed.push(row);
      }
    }
    workspaces.push({ id: r.w.id, name: r.w.name, open, delayed: late });
  }
  leads.sort(
    (a, b) =>
      a.job.entered_at.localeCompare(b.job.entered_at) ||
      a.job.job_number.localeCompare(b.job.job_number),
  );
  delayed.sort((a, b) => overdueMs(b, nowMs) - overdueMs(a, nowMs));
  return {
    workspaces,
    leads,
    delayed,
    autoCancelAt: ctx.settings.autoCancelAt,
    countryCode: ctx.settings.countryCode,
  };
}

/**
 * Orders entered on each of the last eight days in the company's time zone: first entries that
 * became orders (still-waiting pending leads and cancelled orders are not counted). Counted only,
 * never listed, under the jobs table's own row rules (the person's queue branches).
 */
async function loadOrderDays(
  db: SupabaseClient,
  tenantId: string,
  branchId: string | null,
  board: TodayBoard,
  known: HomePanels["orders"],
): Promise<Array<{ day: string; count: number }> | null> {
  const days = Array.from({ length: ORDER_DAYS }, (_, i) =>
    shiftDay(board.today, i - (ORDER_DAYS - 1)),
  );
  // The same branches the Today board counts: the one picked, else all the person's board
  // branches (the row rules also let in jobs assigned to the person elsewhere, review S1).
  const branches = branchId ? [branchId] : board.branches.map((b) => b.id);
  if (!branches.length) return null;
  // Past days do not change during the day: a refresh reuses them and counts only today.
  const reuse = known && known.length === ORDER_DAYS && known[0]!.day === days[0];
  const counts = await Promise.all(
    days.map(async (day, i) => {
      if (reuse && i < ORDER_DAYS - 1) return known[i]!.count;
      const q = db
        .from("jobs")
        .select("id", { count: "exact", head: true })
        .eq("is_pending_lead", false)
        .is("cancelled_at", null)
        .eq("tenant_id", tenantId)
        .in("branch_id", branches)
        .gte("created_at", zonedDayStart(day, board.time_zone).toISOString())
        .lt("created_at", zonedDayStart(shiftDay(day, 1), board.time_zone).toISOString());
      const { count, error } = await q;
      return error ? null : (count ?? 0);
    }),
  );
  if (counts.some((c) => c === null)) return null;
  return days.map((day, i) => ({ day, count: counts[i]! }));
}
