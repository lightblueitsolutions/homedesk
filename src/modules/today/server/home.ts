import "server-only";
import type { SupabaseClient } from "@supabase/supabase-js";
import { can, type StaffAccess } from "@/core/auth/access";
import { myAnnouncements } from "@/modules/announcements/server/data";
import type { BoardJob, CancelCategory } from "@/modules/jobs/model";
import {
  NO_PANELS,
  isHomeJobDelayed,
  overdueMs,
  type HomeJob,
  type HomeLead,
  type HomePanels,
  type HomeWorkspace,
  type TodayBoard,
  type TodayBranch,
} from "../model";

// The home page panels of the approved prototype (DL-2140), read in one trip (DL-5752). The function
// runs as the signed-in person, so the database decides each row: the workspace boards behind
// jobs.view_queue (the workspace home's own permission and read) and the order counts from the jobs
// table under its row rules. No money read: the cash tile reuses the Today board's own cash figures.

/** Eight days, so today can be set beside the same weekday last week. */
const ORDER_DAYS = 8;

/** What public.home_page answers. */
interface HomeAnswer {
  auto_cancel_at: string;
  country_code: string;
  /** Null for someone who may not see the orders. */
  workspaces: Array<{
    id: string;
    name: string;
    stages: Array<{ id: string; name: string }>;
    jobs: BoardJob[];
  }> | null;
  order_days: Array<{ day: string; count: number }> | null;
  /** The next three stay away on a live refresh: the open page has them. */
  cancel_categories: CancelCategory[] | null;
  /** Every location the row rules name to the person; the page lists ownLocations() of them. */
  locations: TodayBranch[] | null;
  setup: unknown;
}

/** What does not need the Today board's answer, already being read. */
export interface StartedHome {
  branchId: string | null;
  answer: Promise<HomeAnswer | null>;
  announcements: Promise<HomePanels["announcements"]>;
}

/**
 * Starts Home's own read and the announcements beside the Today board instead of after it (DL-5746).
 * Neither promise ever fails: a read that goes wrong gives null, and those panels are left out.
 */
export function startHome(
  db: SupabaseClient,
  branchId: string | null,
  /** On a live refresh, the last answer's day counts: only today is then counted again. */
  known: HomePanels["orders"] = null,
): StartedHome {
  return {
    branchId,
    answer: askHome(db, branchId, known?.length === ORDER_DAYS),
    announcements: myAnnouncements()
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

/**
 * The person's own locations to choose from. Someone who takes orders for other locations may read
 * their names too, but the board is not theirs to open.
 */
export function ownLocations(
  me: Pick<StaffAccess, "branchIds">,
  answer: Pick<HomeAnswer, "locations"> | null,
): TodayBranch[] | undefined {
  if (me.branchIds.length < 2) return undefined;
  return answer?.locations?.filter((b) => me.branchIds.includes(b.id));
}

async function askHome(
  db: SupabaseClient,
  branchId: string | null,
  isRefresh: boolean,
): Promise<HomeAnswer | null> {
  try {
    const { data, error } = await db.rpc("home_page", {
      p_branch_id: branchId,
      p_is_refresh: isRefresh,
    });
    return error || !data ? null : (data as HomeAnswer);
  } catch {
    return null;
  }
}

export async function loadHomePanels(
  db: SupabaseClient,
  me: StaffAccess,
  branchId: string | null,
  board: TodayBoard,
  known: HomePanels["orders"] = null,
  /** What the page already started, used only when it was asked for the same location. */
  started: StartedHome | null = null,
): Promise<HomePanels> {
  const now = started?.branchId === branchId ? started : startHome(db, branchId, known);
  const [answer, announcements] = await Promise.all([now.answer, now.announcements]);
  if (!answer) return { ...NO_PANELS, announcements };
  const orders = board.can.stages ? await orderDays(db, branchId, answer.order_days, known) : null;
  const boards = can(me, "jobs.view_queue") ? boardPanels(answer) : null;
  return { ...NO_PANELS, ...boards, orders, announcements };
}

/**
 * Orders entered on each of the last eight days in the company's time zone. Past days do not change
 * during the day, so a refresh sets today's new count beside the last answer's others; after
 * midnight those are a day old, and all eight are counted once more.
 */
async function orderDays(
  db: SupabaseClient,
  branchId: string | null,
  read: HomeAnswer["order_days"],
  known: HomePanels["orders"],
): Promise<HomePanels["orders"]> {
  if (!read || read.length === ORDER_DAYS) return read;
  const today = read[read.length - 1];
  if (today && known?.length === ORDER_DAYS && known[ORDER_DAYS - 1]!.day === today.day)
    return [...known.slice(0, -1), today];
  return (await askHome(db, branchId, false))?.order_days ?? null;
}

/** The workspaces with their open and late orders, every waiting lead, and the late orders by name. */
function boardPanels(
  answer: HomeAnswer,
): Pick<HomePanels, "workspaces" | "leads" | "delayed" | "autoCancelAt" | "countryCode"> | null {
  if (!answer.workspaces) return null;
  const nowMs = Date.now();
  const workspaces: HomeWorkspace[] = [];
  const leads: HomeLead[] = [];
  const delayed: HomeJob[] = [];
  for (const w of answer.workspaces) {
    const stageName = new Map(w.stages.map((s) => [s.id, s.name]));
    let open = 0;
    let late = 0;
    for (const j of w.jobs) {
      if (j.is_pending_lead) {
        leads.push({ job: j, workspace_id: w.id, workspace_name: w.name });
        continue;
      }
      open += 1;
      const row: HomeJob = {
        id: j.id,
        job_number: j.job_number,
        workspace_id: w.id,
        workspace_name: w.name,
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
    workspaces.push({ id: w.id, name: w.name, open, delayed: late });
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
    autoCancelAt: answer.auto_cancel_at,
    countryCode: answer.country_code,
  };
}
