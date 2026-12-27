import { describe, expect, it } from "vitest";
import {
  actionsFor,
  answerProblems,
  ruleInput,
  ruleProblems,
  stepFrom,
  stepHref,
  type AnswerInput,
} from "./model";
import { JOB, PLAN, RULE, rule, step } from "./sample";

const say = (more: Partial<AnswerInput>): AnswerInput => ({
  answer: "done",
  declinedReason: null,
  reasonText: "",
  callBackOn: "",
  callOn: "",
  ...more,
});

describe("an answer", () => {
  const check = (more: Partial<AnswerInput>, action = "none" as const) =>
    answerProblems(say(more), action, "2027-01-10");
  it("needs a reason when the customer said no, in words for another reason", () => {
    expect(check({ answer: "customer_declined" })).toEqual(["reason_needed"]);
    expect(check({ answer: "customer_declined", declinedReason: "other" })).toEqual([
      "reason_text_needed",
    ]);
    expect(check({ answer: "customer_declined", declinedReason: "price" })).toEqual([]);
  });
  it("takes a day from today on, and nothing that is no day", () => {
    const no = { answer: "customer_declined", declinedReason: "price" } as const;
    expect(check({ ...no, callBackOn: "2027-01-09" })).toEqual(["day_invalid"]);
    expect(check({ ...no, callBackOn: "2027-02-30" })).toEqual(["day_invalid"]);
    expect(check({ ...no, callBackOn: "2027-01-10" })).toEqual([]);
  });
  it("needs the day of a follow-up call only when the call is made", () => {
    const call = "add_follow_up_call" as const;
    expect(answerProblems(say({}), call, "2027-01-10")).toEqual(["day_needed"]);
    expect(answerProblems(say({ answer: "not_now" }), call, "2027-01-10")).toEqual([]);
  });
});

describe("the form behind a suggestion", () => {
  it("opens filled in, and knows on saving what it was opened for", () => {
    const again = stepHref(step(), { jobId: JOB })!;
    expect(again).toBe(`/recurring/new?job=${JOB}&step=${RULE}`);
    expect(stepFrom(Object.fromEntries(new URL(again, "https://x.invalid").searchParams))).toEqual({
      ruleId: RULE,
      about: { jobId: JOB },
    });
    const other = stepHref(step({ action: "new_first_entry", action_workspace_id: PLAN }), {
      planId: PLAN,
    });
    expect(other).toBe(`/jobs/new?w=${PLAN}&plan=${PLAN}&step=${RULE}`);
  });
  it("is not there for a message, a call or nothing", () => {
    expect(stepHref(step({ action: "none" }), { jobId: JOB })).toBeNull();
    expect(stepHref(step({ action: "send_template" }), { jobId: JOB })).toBeNull();
  });
  it("takes nothing else from the address", () => {
    expect(stepFrom({ step: "x", job: JOB })).toBeNull();
    expect(stepFrom({ step: RULE })).toBeNull();
    expect(stepFrom({ step: [RULE], job: JOB })).toBeNull();
  });
});

describe("a rule", () => {
  it("starts after a finished order, only without a recurring order, and on", () => {
    expect(ruleInput(null, "w")).toMatchObject({
      shownAfter: "job_completed",
      onlyWithoutPlan: true,
      active: true,
    });
  });
  it("names what is missing", () => {
    expect(ruleProblems(ruleInput(null, ""))).toEqual([
      "name_invalid",
      "text_invalid",
      "workspace_invalid",
    ]);
    const filled = { ...ruleInput(rule(), ""), actionWorkspaceId: "", actionTemplateId: "" };
    expect(ruleProblems({ ...filled, action: "new_first_entry" })).toEqual([
      "action_workspace_invalid",
    ]);
    expect(ruleProblems({ ...filled, action: "send_template" })).toEqual([
      "action_template_invalid",
    ]);
    expect(
      ruleProblems({ ...filled, action: "send_template", shownAfter: "plan_expired" }),
    ).toEqual(["action_not_there"]);
  });
  it("offers only what the company has, and keeps what was chosen", () => {
    const off = { recurring: false, leads: false };
    expect(actionsFor(off, "job_completed", "none")).toEqual([
      "new_first_entry",
      "send_template",
      "none",
    ]);
    expect(actionsFor(off, "plan_expired", "create_recurring_plan")).toEqual([
      "create_recurring_plan",
      "new_first_entry",
      "none",
    ]);
  });
});
