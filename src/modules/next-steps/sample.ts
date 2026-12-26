import type { NextStep, NextSteps, Rule } from "./model";

// Made-up records for the tests of this module.
export const JOB = "d9100000-0000-4000-8000-000000000001";
export const PLAN = "d9200000-0000-4000-8000-000000000001";
export const RULE = "d9300000-0000-4000-8000-000000000001";
export const RULE_2 = "d9300000-0000-4000-8000-000000000002";
export const WORKSPACE = "d9400000-0000-4000-8000-000000000001";
export const WORKSPACE_2 = "d9400000-0000-4000-8000-000000000002";
export const TEMPLATE = "d9500000-0000-4000-8000-000000000001";

export const step = (more: Partial<NextStep> = {}): NextStep => ({
  rule_id: RULE,
  text: "Offer it every month",
  action: "create_recurring_plan",
  customer_id: "d9600000-0000-4000-8000-000000000001",
  workspace_id: WORKSPACE,
  branch_id: "d9700000-0000-4000-8000-000000000001",
  template_id: null,
  action_workspace_id: null,
  action_workspace_name: null,
  can_act: true,
  can_call_back: true,
  must_answer: false,
  ...more,
});

export const steps = (...list: NextStep[]): NextSteps => ({
  today: "2027-01-10",
  steps: list.length ? list : [step()],
});

export const rule = (more: Partial<Rule> = {}): Rule => ({
  id: RULE,
  workspace_id: WORKSPACE,
  name: "Monthly offer",
  shown_after: "job_completed",
  suggestion_text: "Offer it every month",
  action: "create_recurring_plan",
  action_workspace_id: null,
  action_template_id: null,
  is_only_without_active_plan: true,
  is_active: true,
  ...more,
});
