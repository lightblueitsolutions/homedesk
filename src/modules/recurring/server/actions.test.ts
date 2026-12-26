import { beforeEach, describe, expect, it, vi } from "vitest";
import { keyed } from "@/core/idempotency/keyed";
import { startInput } from "../model";
import { ITEM_ID, PLAN_ID, form, person } from "../sample";

type Answer = { data: unknown; error: unknown };
const rpc = vi.fn(async (fn: string, args: Record<string, unknown>): Promise<Answer> => ({
  data: { ok: true, data: { fn, id: args.p_action === "file_add" ? "f1" : undefined } },
  error: null,
}));
let who: { kind: string; tenantId: string } | null = null;
let plan: { customer_id: string } | null = null;
const upload = vi.fn(async (path: string) => ({ data: { path, token: "once" }, error: null }));
const signed = vi.fn(async () => ({ data: { signedUrl: "https://files.invalid/a" } }));

vi.mock("server-only", () => ({}));
vi.mock("next/headers", () => ({ headers: async () => new Headers() }));
vi.mock("@/core/auth/access", () => ({ getAccess: async () => who }));
vi.mock("@/core/auth/request", () => ({ visitorIp: () => "198.18.0.1" }));
vi.mock("@/core/auth/sign-in", () => ({ currentSessionId: async () => "session" }));
vi.mock("@/core/auth/supabase", () => ({
  serverKeyClient: () => ({ rpc }),
  userClient: async () => ({
    from: () => ({ select: () => ({ eq: () => ({ maybeSingle: async () => ({ data: plan }) }) }) }),
    storage: { from: () => ({ createSignedUploadUrl: upload, createSignedUrl: signed }) },
  }),
}));

const a = await import("./actions");
const sent = () => {
  const p = rpc.mock.calls.at(-1)![1] as Record<string, unknown>;
  return { action: p.p_action, args: (p.p_args ?? p.p) as Record<string, unknown> };
};
const input = () => ({ ...startInput(form()), needs_text: "Ten boxes" });
const file = { jobId: PLAN_ID, fileName: "yes.pdf", mimeType: "application/pdf", size: 2000 };

beforeEach(() => {
  rpc.mockClear();
  upload.mockClear();
  who = { kind: "staff", tenantId: "t1" };
  plan = { customer_id: person.customer };
});

describe("the recurring order actions", () => {
  it("do nothing for somebody who is not signed in as staff", async () => {
    who = null;
    const all = await Promise.all([
      keyed(a.createPlan, "test")(person.customer, input()),
      keyed(a.setPlanState, "test")(PLAN_ID, "pause", "On holiday"),
      keyed(a.finishItem, "test")(ITEM_ID),
      keyed(a.prepareApproval, "test")(file as never),
      keyed(a.saveMaxMonths, "test")(6),
    ]);
    expect(all.every((r) => !r.ok && r.errors[0] === "not_signed_in")).toBe(true);
    expect(await a.approvalLink("t1/customers/x.pdf")).toBeNull();
    expect(await a.refreshCalls({ mine: false, branchId: "" })).toBeNull();
    expect(rpc).not.toHaveBeenCalled();
  });

  it("send the form as typed, with nothing the form does not have", async () => {
    await keyed(a.createPlan, "test")(person.customer, { ...input(), tenant_id: "other" } as never);
    expect(sent().action).toBe("create");
    expect(sent().args).toMatchObject({
      customer_id: person.customer,
      needs_text: "Ten boxes",
      person_id: null,
      days_ahead: "2",
    });
    expect(sent().args).not.toHaveProperty("tenant_id");
  });

  it("refuse a shape the screens never send before the database is asked", async () => {
    const bad = await Promise.all([
      keyed(a.createPlan, "test")("nobody", input()),
      keyed(a.createPlan, "test")(person.customer, { ...input(), needs_text: 5 } as never),
      keyed(a.setPlanState, "test")(PLAN_ID, "delete" as never, "x"),
      keyed(a.changeDate, "test")(PLAN_ID, "2027-02-30", null, "x"),
      keyed(a.recordCall, "test")({ itemId: null, planId: null } as never),
      keyed(a.openMessage, "test")({ planId: PLAN_ID }, "cancelled" as never),
      keyed(a.saveMaxMonths, "test")(2.5),
    ]);
    expect(bad.every((r) => !r.ok)).toBe(true);
    expect(rpc).not.toHaveBeenCalled();
  });

  it("keep a reason only for a no", async () => {
    const base = { itemId: ITEM_ID, planId: null, nextCallAt: null, callBackOn: "2027-06-01" };
    await keyed(
      a.recordCall,
      "test",
    )({
      ...base,
      outcome: "confirmed",
      declinedReason: "price",
      reason: "left over",
    });
    expect(sent().args).toMatchObject({
      item_id: ITEM_ID,
      outcome: "confirmed",
      declined_reason: null,
      reason: null,
      call_back_on: null,
    });
    await keyed(
      a.recordCall,
      "test",
    )({
      ...base,
      outcome: "declined",
      declinedReason: "price",
      reason: "Too much",
    });
    expect(sent().args).toMatchObject({ reason: "Too much", call_back_on: "2027-06-01" });
  });

  it("record the file before storage gives a place for it, inside this company and customer", async () => {
    const r = await keyed(a.prepareApproval, "test")(file as never);
    expect(r.ok).toBe(true);
    expect(sent().action).toBe("file_add");
    const path = String(sent().args.storage_path);
    expect(path).toMatch(
      new RegExp(`^t1/customers/${person.customer}/plans/${PLAN_ID}/[0-9a-f-]{36}\\.pdf$`),
    );
    expect(upload).toHaveBeenCalledWith(path);
    plan = null;
    const none = await keyed(a.prepareApproval, "test")(file as never);
    expect(none).toEqual({ ok: false, errors: ["plan_not_found"] });
    const wrong = await keyed(
      a.prepareApproval,
      "test",
    )({ ...file, mimeType: "text/html" } as never);
    expect(wrong).toEqual({ ok: false, errors: ["file_type_invalid"] });
    expect(upload).toHaveBeenCalledTimes(1);
  });

  it("open only a file of this company", async () => {
    expect(await a.approvalLink("t1/customers/c/plans/p/a.pdf")).toBe("https://files.invalid/a");
    expect(await a.approvalLink("t2/customers/c/plans/p/a.pdf")).toBeNull();
    expect(await a.approvalLink("t1/customers/../../t2/a.pdf")).toBeNull();
  });

  it("give back the refusal of the database as a key the screen has words for", async () => {
    rpc.mockResolvedValueOnce({ data: null, error: { hint: "date_closed", code: "P0001" } });
    const r = await keyed(a.changeDate, "test")(PLAN_ID, "2027-02-05", "2027-02-07", "On holiday");
    expect(r).toEqual({ ok: false, errors: ["date_closed"] });
  });
});
