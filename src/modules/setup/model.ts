// Phase 4 section 5: the Owner's setup wizard. Steps, where each is done in HomeDesk, and which can
// be skipped. Every step uses a module in every plan, so no step is ever hidden by the plan (DL-1542).

export const SETUP_STEPS = [
  { key: "company", path: "/settings/company", required: true },
  { key: "branch", path: "/branches/new", required: true },
  { key: "workspaces", path: "/settings/workspaces", required: true },
  { key: "payment_modes", path: "/settings/payment-modes", required: false },
  { key: "transport", path: "/settings/transport", required: false },
  { key: "staff", path: "/staff/new", required: false },
  { key: "templates", path: "/settings/message-templates", required: false },
  { key: "incentive", path: "/earnings/rules", required: false },
] as const;
export type SetupStepKey = (typeof SETUP_STEPS)[number]["key"];

export interface SetupState {
  done: string[];
  skipped: string[];
  finished: boolean;
}

/** Reads the saved progress; no row means a company set up before onboarding: finished. */
export function parseSetup(row: unknown): SetupState {
  if (!row || typeof row !== "object") return { done: [], skipped: [], finished: true };
  const r = row as { done_steps?: unknown; skipped_steps?: unknown; finished_at?: unknown };
  const list = (v: unknown) => (Array.isArray(v) ? v.filter((x) => typeof x === "string") : []);
  return {
    done: list(r.done_steps),
    skipped: list(r.skipped_steps),
    finished: Boolean(r.finished_at),
  };
}

/** True when steps 1 to 3 are done, so "Start using HomeDesk" may be pressed. */
export function canFinish(s: SetupState): boolean {
  return SETUP_STEPS.filter((x) => x.required).every((x) => s.done.includes(x.key));
}
