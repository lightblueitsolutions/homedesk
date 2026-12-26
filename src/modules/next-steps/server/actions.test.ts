import { beforeEach, describe, expect, it, vi } from "vitest";
import { keyed } from "@/core/idempotency/keyed";
import { ruleInput, type AnswerInput } from "../model";
import { JOB, PLAN, RULE, WORKSPACE, rule } from "../sample";

type Answer = { data: unknown; error: { hint?: string; code?: string } | null };
let result: Answer;
let access: { kind: string; isOwner: boolean } | null;
const rpc = vi.fn(async () => result);
const createPlan = vi.fn();
const createEntry = vi.fn();

vi.mock("server-only", () => ({}));
vi.mock("next/headers", () => ({ headers: async () => new Headers() }));
vi.mock("@/core/auth/access", () => ({ getAccess: async () => access }));
vi.mock("@/core/auth/request", () => ({ visitorIp: () => "198.18.0.1" }));
vi.mock("@/core/auth/sign-in", () => ({ currentSessionId: async () => "session" }));
vi.mock("@/core/auth/supabase", () => ({
  serverKeyClient: () => ({ rpc }),
  userClient: async () => ({ rpc }),
}));
vi.mock("@/modules/recurring/server/actions", () => ({ createPlan }));
vi.mock("@/app/(staff)/jobs/actions", () => ({ createEntry }));

const a = await import("./actions");
const sent = () => {
  const p = (rpc.mock.calls.at(-1) as unknown as [string, Record<string, unknown>])[1];
  return { door: p.p_door, action: p.p_action, args: p.p_args as Record<string, unknown> };
};
const no: AnswerInput = {
  answer: "customer_declined",
  declinedReason: "price",
  reasonText: "",
  callBackOn: "",
  callOn: "",
};
const step = { ruleId: RULE, about: { jobId: JOB } };

beforeEach(() => {
  rpc.mockClear();
  createPlan.mockReset().mockResolvedValue({ ok: true, data: { plan_id: PLAN } });
  createEntry.mockReset().mockResolvedValue({ ok: true, data: { jobs: [] } });
  result = { data: { ok: true, data: {} }, error: null };
  access = { kind: "staff", isOwner: true };
});

describe("the next-step actions", () => {
  it("send an answer for the order it was given on", async () => {
    expect(await keyed(a.answerStep, "test")({ jobId: JOB }, RULE, no)).toEqual({ ok: true });
    expect(sent()).toMatchObject({
      door: "next_step_action",
      action: "answer",
      args: { job_id: JOB, rule_id: RULE, declined_reason: "price", call_back_on: null },
    });
    expect(sent().args).not.toHaveProperty("made_plan_id");
  });

  it("do nothing for somebody who is not signed in", async () => {
    access = null;
    expect(await keyed(a.answerStep, "test")({ jobId: JOB }, RULE, no)).toEqual({
      ok: false,
      errors: ["not_signed_in"],
    });
    expect(await a.refreshDeclined({ branchId: "", workspaceId: "", search: "" }, 1)).toBeNull();
    expect(rpc).not.toHaveBeenCalled();
  });

  it("refuse a shape the screens never send before the database is asked", async () => {
    const bad = await Promise.all([
      keyed(a.answerStep, "test")({ jobId: "x" }, RULE, no),
      keyed(a.answerStep, "test")({ jobId: JOB }, RULE, { ...no, answer: "maybe" as never }),
      keyed(a.answerStep, "test")({ jobId: JOB }, RULE, { ...no, callBackOn: "2027-02-30" }),
      keyed(a.answerStep, "test")({ jobId: JOB }, RULE, { ...no, declinedReason: "mood" as never }),
      keyed(a.saveRule, "test")({ ...ruleInput(rule(), ""), workspaceId: "x" }),
      keyed(a.saveRule, "test")({ ...ruleInput(rule(), ""), action: "delete_all" as never }),
      keyed(a.saveMustAnswer, "test")(WORKSPACE, "yes" as never),
    ]);
    expect(bad.every((r) => !r.ok)).toBe(true);
    expect(rpc).not.toHaveBeenCalled();
  });

  it("keep the rules for the Owner", async () => {
    access = { kind: "staff", isOwner: false };
    const all = await Promise.all([
      keyed(a.saveRule, "test")(ruleInput(rule(), "")),
      keyed(a.saveMustAnswer, "test")(WORKSPACE, true),
    ]);
    expect(all).toEqual([
      { ok: false, errors: ["not_allowed"] },
      { ok: false, errors: ["not_allowed"] },
    ]);
    expect(rpc).not.toHaveBeenCalled();
  });

  it("write done with the recurring order that was made", async () => {
    const r = await keyed(a.createPlanForStep.bind(null, step), "test")("c1", {} as never);
    expect(r).toEqual({ ok: true, data: { plan_id: PLAN } });
    expect(sent().args).toEqual({
      job_id: JOB,
      rule_id: RULE,
      answer: "done",
      made_plan_id: PLAN,
    });
  });

  it("name the orders that were made, for the database to find the one that was suggested", async () => {
    createEntry.mockResolvedValue({
      ok: true,
      data: { jobs: [{ id: JOB }, { id: PLAN }] },
    });
    await keyed(a.createEntryForStep.bind(null, step), "test")({} as never);
    expect(sent().args).toEqual({
      job_id: JOB,
      rule_id: RULE,
      answer: "done",
      made_job_ids: [JOB, PLAN],
    });
  });

  it("write nothing when the form was refused", async () => {
    createPlan.mockResolvedValue({ ok: false, errors: ["address_needed"] });
    createEntry.mockResolvedValue({ ok: false, errors: ["mobile_invalid"] });
    await keyed(a.createPlanForStep.bind(null, step), "test")("c1", {} as never);
    await keyed(a.createEntryForStep.bind(null, step), "test")({} as never);
    expect(rpc).not.toHaveBeenCalled();
  });

  it("never turn a saved order into an error", async () => {
    result = { data: null, error: { hint: "not_there" } };
    expect((await keyed(a.createEntryForStep.bind(null, step), "test")({} as never)).ok).toBe(true);
    rpc.mockRejectedValueOnce(new Error("away"));
    expect((await keyed(a.createEntryForStep.bind(null, step), "test")({} as never)).ok).toBe(true);
  });

  it("give back the refusal of the database as a key the screen has words for", async () => {
    result = { data: null, error: { hint: "reason_needed", code: "P0001" } };
    expect(await keyed(a.answerStep, "test")({ planId: PLAN }, RULE, no)).toEqual({
      ok: false,
      errors: ["reason_needed"],
    });
  });
});
