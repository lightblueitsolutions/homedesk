// Delay alerts (Phase 2 section 10): the per-workspace settings as the screen sees them, and the
// same limits the database checks (dispatch 5 to 1,440 minutes, completion 5 to 2,880 minutes).

export interface DelaySettings {
  id: string;
  workspaceId: string;
  workspaceName: string;
  isWorkspaceActive: boolean;
  dispatchWithinMinutes: number;
  completeWithinMinutes: number;
  isAssignedAlerted: boolean;
  isBranchManagerAlerted: boolean;
  isReceptionistAlerted: boolean;
}

export type DelayPatch = Pick<
  DelaySettings,
  | "dispatchWithinMinutes"
  | "completeWithinMinutes"
  | "isAssignedAlerted"
  | "isBranchManagerAlerted"
  | "isReceptionistAlerted"
>;

export const DISPATCH_RANGE = [5, 1440] as const;
export const COMPLETE_RANGE = [5, 2880] as const;

export const DELAY_ERRORS = [
  "not_signed_in",
  "not_allowed",
  "dispatch_invalid",
  "complete_invalid",
  "value_invalid",
  "failed",
] as const;
export type DelayErrorKey = (typeof DELAY_ERRORS)[number];
export type DelayResult = { ok: true } | { ok: false; errors: DelayErrorKey[] };

const KNOWN = new Set<string>(DELAY_ERRORS);

/** The language keys for a database refusal (its HINT carries the rule key). */
export function delayErrorKeys(
  e: { hint?: string | null; code?: string | null } | null,
): DelayErrorKey[] {
  if (!e) return ["failed"];
  const parts = (e.hint ?? "")
    .split(",")
    .map((p) => p.trim())
    .filter((p) => KNOWN.has(p)) as DelayErrorKey[];
  if (parts.length) return parts;
  if (e.code === "42501") return ["not_allowed"];
  if (e.code === "22023") return ["value_invalid"];
  return ["failed"];
}

const inRange = (n: unknown, [lo, hi]: readonly [number, number]) =>
  typeof n === "number" && Number.isInteger(n) && n >= lo && n <= hi;

/** Problems with a patch as typed (empty when fine). */
export function delayProblems(p: DelayPatch): DelayErrorKey[] {
  const out: DelayErrorKey[] = [];
  if (!inRange(p.dispatchWithinMinutes, DISPATCH_RANGE)) out.push("dispatch_invalid");
  if (!inRange(p.completeWithinMinutes, COMPLETE_RANGE)) out.push("complete_invalid");
  return out;
}

/** A database row as the screen sees it. */
export function fromRow(r: Record<string, unknown>, name: string, active: boolean): DelaySettings {
  return {
    id: r.id as string,
    workspaceId: r.workspace_id as string,
    workspaceName: name,
    isWorkspaceActive: active,
    dispatchWithinMinutes: Number(r.dispatch_within_minutes),
    completeWithinMinutes: Number(r.complete_within_minutes),
    isAssignedAlerted: Boolean(r.is_assigned_alerted),
    isBranchManagerAlerted: Boolean(r.is_branch_manager_alerted),
    isReceptionistAlerted: Boolean(r.is_receptionist_alerted),
  };
}
