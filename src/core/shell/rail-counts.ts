import type { MenuWorkspace, RailCounts } from "./AppShell";
import type { StaffFrame } from "./frame";

/**
 * The small numbers on the left menu: pending leads waiting on the workspace home (red), my open
 * leads, and open complaints. They come with the frame's one read, made as the signed-in person, so
 * row rules decide what they count. Without that read the menu simply shows no number.
 */
export function railCounts(frame: StaffFrame | null): RailCounts {
  const out: RailCounts = {};
  if (!frame) return out;
  const pending = Object.values(frame.pending).reduce((sum, n) => sum + n, 0);
  if (pending > 0) out["jobs-home"] = { count: pending, alert: true };
  if (frame.my_leads > 0) out["leads-mine"] = { count: frame.my_leads };
  if (frame.complaints > 0) out["complaints-list"] = { count: frame.complaints, alert: true };
  return out;
}

/**
 * The workspaces shown as their own rows under Workspace home (Ibrahim, 3 Dec 2026): the active
 * ones switched on in at least one of the person's branches, in the company's order (the same
 * rule as the workspace home), each with its waiting pending leads. They are counted in the
 * database, so a badge never stops quietly at a limit (audit PERF-01, DL-5350).
 */
export function menuWorkspaces(
  frame: StaffFrame | null,
  branchIds: readonly string[],
): MenuWorkspace[] {
  if (!frame) return [];
  const mine = new Set(branchIds);
  const open = new Set(
    frame.branch_workspaces.filter((l) => mine.has(l.branch_id)).map((l) => l.workspace_id),
  );
  return frame.workspaces
    .filter((w) => open.has(w.id))
    .map((w) => ({ id: w.id, name: w.display_name, pending: frame.pending[w.id] ?? 0 }));
}
