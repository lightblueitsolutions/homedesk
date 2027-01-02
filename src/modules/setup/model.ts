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

/**
 * What the Super Admin does with a step; "open" is written down when its screen is opened. "show"
 * brings the steps back after the start and "finish" puts them away (DL-5867).
 */
export type Mark = (
  step: string | null,
  action: "open" | "done" | "skip" | "finish" | "show",
) => Promise<{ ok: boolean; error?: string }>;

/** What is really set for a step, read when the list is shown. */
export interface SetupFact {
  step: SetupStepKey;
  text: string;
}

export type SetupStep = (typeof SETUP_STEPS)[number];

/** The first step that is neither done nor skipped; null when only the summary is left. */
export const nextStep = (s: SetupState): SetupStep | null =>
  SETUP_STEPS.find((x) => !s.done.includes(x.key) && !s.skipped.includes(x.key)) ?? null;

/** The screens of a step: its own page and everything under the list it belongs to. */
export const stepRoot = (s: SetupStep): string => s.path.replace(/\/new$/, "");
export const stepOfPath = (path: string): SetupStep | null =>
  SETUP_STEPS.find((s) => path === stepRoot(s) || path.startsWith(`${stepRoot(s)}/`)) ?? null;
