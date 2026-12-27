import { errorCodesFrom } from "@/core/errors/codes";
import { DECLINED_REASONS, type DeclinedReason } from "@/modules/recurring/model";

// The next-step helper (Phase 2 section 6, docs/next-steps.md): what the Owner wants suggested
// after a first entry, a finished order, a good rating or an ended recurring order, and what was
// answered. The database decides what shows and to whom; these are its shapes and the words.

export const MOMENTS = [
  "job_completed",
  "first_entry_saved",
  "rating_received",
  "plan_expired",
] as const;
export type Moment = (typeof MOMENTS)[number];

export const ACTIONS = [
  "create_recurring_plan",
  "new_first_entry",
  "send_template",
  "add_follow_up_call",
  "none",
] as const;
export type StepAction = (typeof ACTIONS)[number];

export { DECLINED_REASONS, type DeclinedReason };

/** The order, or the ended recurring order, that the suggestions belong to. */
export type About = { jobId: string } | { planId: string };
export const aboutId = (a: About) => ("jobId" in a ? a.jobId : a.planId);

export interface NextStep {
  rule_id: string;
  text: string;
  action: StepAction;
  customer_id: string;
  workspace_id: string;
  branch_id: string;
  template_id: string | null;
  action_workspace_id: string | null;
  action_workspace_name: string | null;
  /** This person may do what is suggested; otherwise it is left to somebody who may. */
  can_act: boolean;
  /** A day to call back can be given with a "no". */
  can_call_back: boolean;
  /** The workspace asks for an answer before the suggestion is closed. */
  must_answer: boolean;
}

export interface NextSteps {
  today: string;
  steps: NextStep[];
}

export type Answer = "done" | "not_now" | "customer_declined";

export interface AnswerInput {
  answer: Answer;
  declinedReason: DeclinedReason | null;
  reasonText: string;
  callBackOn: string;
  /** The day of the follow-up call, when that is what was suggested. */
  callOn: string;
}

export const NEXT_STEP_ERRORS = [
  "not_signed_in",
  "not_allowed",
  "not_there",
  "value_invalid",
  "reason_needed",
  "reason_text_needed",
  "day_needed",
  "day_invalid",
  "no_contact",
  "company_read_only",
  "name_invalid",
  "text_invalid",
  "workspace_invalid",
  "action_workspace_invalid",
  "action_template_invalid",
  "action_not_there",
  "rule_not_found",
  "failed",
] as const;
export type NextStepError = (typeof NEXT_STEP_ERRORS)[number];
export type NextStepResult = { ok: true } | { ok: false; errors: NextStepError[] };
/** What the person can put right in the form; any other refusal never holds them there. */
export const canRepair = (e: NextStepError) =>
  ["reason_needed", "reason_text_needed", "day_needed", "day_invalid", "no_contact"].includes(e);
const KNOWN = new Set<string>(NEXT_STEP_ERRORS);

export const nextStepErrors = (
  e: { hint?: string | null; code?: string | null } | null,
): NextStepError[] =>
  errorCodesFrom<NextStepError>(e, KNOWN, { "42501": "not_allowed", "22023": "value_invalid" });

export const isUuid = (v: unknown): v is string =>
  typeof v === "string" && /^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(v);
export const isDay = (v: unknown): v is string =>
  typeof v === "string" &&
  /^\d{4}-\d{2}-\d{2}$/.test(v) &&
  !Number.isNaN(Date.parse(`${v}T00:00:00Z`)) &&
  new Date(`${v}T00:00:00Z`).toISOString().startsWith(v);

/** What is still missing in an answer; the database checks the same again. */
export function answerProblems(i: AnswerInput, action: StepAction, today: string): NextStepError[] {
  const out: NextStepError[] = [];
  const day = (v: string) => {
    if (!isDay(v) || v < today) out.push("day_invalid");
  };
  if (i.answer === "customer_declined") {
    if (!i.declinedReason) out.push("reason_needed");
    else if (i.declinedReason === "other" && !i.reasonText.trim()) out.push("reason_text_needed");
    if (i.callBackOn) day(i.callBackOn);
  } else if (i.answer === "done" && action === "add_follow_up_call") {
    if (i.callOn) day(i.callOn);
    else out.push("day_needed");
  }
  return out;
}

/** The form that does what is suggested, filled in; it writes "done" when it is saved. */
export function stepHref(s: NextStep, about: About): string | null {
  const from = "jobId" in about ? `job=${about.jobId}` : `plan=${about.planId}`;
  if (s.action === "create_recurring_plan") return `/recurring/new?${from}&step=${s.rule_id}`;
  if (s.action === "new_first_entry")
    return `/jobs/new?w=${s.action_workspace_id}&${from}&step=${s.rule_id}`;
  return null;
}

/** What a form was opened for, from its address; null when it was opened by itself. */
export function stepFrom(q: {
  step?: unknown;
  job?: unknown;
  plan?: unknown;
}): { ruleId: string; about: About } | null {
  if (!isUuid(q.step)) return null;
  if (isUuid(q.job)) return { ruleId: q.step, about: { jobId: q.job } };
  if (isUuid(q.plan)) return { ruleId: q.step, about: { planId: q.plan } };
  return null;
}

// ------------------------------------------------------------------------------- the Owner's rules

export interface Rule {
  id: string;
  workspace_id: string;
  name: string;
  shown_after: Moment;
  suggestion_text: string;
  action: StepAction;
  action_workspace_id: string | null;
  action_template_id: string | null;
  is_only_without_active_plan: boolean;
  is_active: boolean;
}

export interface RuleInput {
  id: string | null;
  workspaceId: string;
  name: string;
  shownAfter: Moment;
  text: string;
  action: StepAction;
  actionWorkspaceId: string;
  actionTemplateId: string;
  onlyWithoutPlan: boolean;
  active: boolean;
}

export interface RuleWorkspace {
  id: string;
  name: string;
  is_active: boolean;
  /** An answer is needed before the suggestion can be closed. */
  must_answer: boolean;
}

export interface RulesPage {
  rules: Rule[];
  workspaces: RuleWorkspace[];
  templates: Array<{ id: string; name: string; workspace_id: string }>;
  modules: { recurring: boolean; leads: boolean };
}

export function ruleInput(r: Rule | null, workspaceId: string): RuleInput {
  return r
    ? {
        id: r.id,
        workspaceId: r.workspace_id,
        name: r.name,
        shownAfter: r.shown_after,
        text: r.suggestion_text,
        action: r.action,
        actionWorkspaceId: r.action_workspace_id ?? "",
        actionTemplateId: r.action_template_id ?? "",
        onlyWithoutPlan: r.is_only_without_active_plan,
        active: r.is_active,
      }
    : {
        id: null,
        workspaceId,
        name: "",
        shownAfter: "job_completed",
        text: "",
        action: "none",
        actionWorkspaceId: "",
        actionTemplateId: "",
        onlyWithoutPlan: true,
        active: true,
      };
}

export function ruleProblems(i: RuleInput): NextStepError[] {
  const out: NextStepError[] = [];
  if (i.name.trim().length < 2) out.push("name_invalid");
  if (!i.text.trim()) out.push("text_invalid");
  if (!i.workspaceId) out.push("workspace_invalid");
  if (i.action === "new_first_entry" && !i.actionWorkspaceId) out.push("action_workspace_invalid");
  if (i.action === "send_template") {
    if (i.shownAfter === "plan_expired") out.push("action_not_there");
    else if (!i.actionTemplateId) out.push("action_template_invalid");
  }
  return out;
}

/** Why a rule that is in use never comes up, when that is so. */
export function neverComesUp(
  r: Rule,
  p: RulesPage,
): "recurring_off" | "leads_off" | "template_off" | "workspace_off" | null {
  if (!r.is_active) return null;
  if (
    (r.action === "create_recurring_plan" || r.shown_after === "plan_expired") &&
    !p.modules.recurring
  )
    return "recurring_off";
  if (r.action === "add_follow_up_call" && !p.modules.leads) return "leads_off";
  if (r.action === "send_template" && !p.templates.some((m) => m.id === r.action_template_id))
    return "template_off";
  if (
    r.action === "new_first_entry" &&
    !p.workspaces.some((w) => w.id === r.action_workspace_id && w.is_active)
  )
    return "workspace_off";
  return null;
}

/** The actions the company can choose now; one already chosen stays, so it can be read. */
export const actionsFor = (m: RulesPage["modules"], shownAfter: Moment, now: StepAction) =>
  ACTIONS.filter(
    (a) =>
      a === now ||
      (a === "create_recurring_plan"
        ? m.recurring
        : a === "add_follow_up_call"
          ? m.leads
          : a === "send_template"
            ? shownAfter !== "plan_expired"
            : true),
  );

// ---------------------------------------------------------------------------- who said no when asked

export interface DeclinedRow {
  id: string;
  customer_id: string;
  customer_name: string | null;
  mobile: string | null;
  workspace_name: string | null;
  branch_name: string | null;
  declined_reason: DeclinedReason;
  reason_text: string | null;
  call_back_on: string | null;
  at: string;
  by: string | null;
}
export interface DeclinedList {
  total: number;
  page: number;
  page_size: number;
  rows: DeclinedRow[];
}
