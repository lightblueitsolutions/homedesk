import { beforeEach, describe, expect, it, vi } from "vitest";
import { act, cleanup, fireEvent, render, screen, within } from "@testing-library/react";
import type { JobReferral, PromoterPayLine, ReferralSettings } from "./model";

const refresh = vi.fn();
vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh }) }));

const { MyPromoterPayCard } = await import("./components/MyPromoterPayCard");
const { PromoterPayScreen } = await import("./components/PromoterPayScreen");
const { ReferralJobCard } = await import("./components/ReferralJobCard");
const { ReferralSettingsScreen } = await import("./components/ReferralSettingsScreen");

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
type Answer = { ok: true; data: unknown } | { ok: false; errors: string[] };
const door = (data: unknown = {}) =>
  vi.fn<(input: unknown, key: string) => Promise<Answer>>(async () => ({ ok: true, data }));
const no = (error: string): Answer => ({ ok: false, errors: [error] });
const press = (name: string) =>
  act(async () => fireEvent.click(screen.getByRole("button", { name })));
const type = (label: string | RegExp, value: string) =>
  fireEvent.change(screen.getByLabelText(label), { target: { value } });

beforeEach(() => refresh.mockClear());

const line = (n: number, over: Partial<PromoterPayLine> = {}): PromoterPayLine => ({
  id: id(n),
  kind: "pay",
  promoter_id: id(80),
  amount: "200.00",
  status: "pending_approval",
  earned_on: "2026-11-23",
  promoter: "Ravi",
  is_staff: false,
  is_mine: false,
  job_id: id(100 + n),
  job_number: `PD-00000${n}`,
  branch_id: id(90),
  reject_reason: null,
  settle_note: null,
  settled_at: null,
  can_decide: true,
  can_settle: false,
  ...over,
});

describe("promoter pay", () => {
  const start = (lines: PromoterPayLine[]) => {
    const load = vi.fn(async (asked: { month: string; status: unknown }) => ({
      month: asked.month,
      lines,
    }));
    const a = { load, decide: door({ count: 1 }), settle: door({ count: 1 }) };
    render(
      <PromoterPayScreen
        initial={{ month: "2026-01", lines }}
        currency="INR"
        actions={a as never}
      />,
    );
    return a;
  };
  const pick = (n: number) =>
    act(async () =>
      fireEvent.click(screen.getByRole("switch", { name: `Select row: Ravi, job PD-00000${n}` })),
    );
  const disabled = (name: string) =>
    (screen.getByRole("button", { name }) as HTMLButtonElement).disabled;

  it("reads one month back and forward over the turn of the year, and keeps the chosen status", async () => {
    const a = start([line(1)]);
    await press("Previous month");
    expect(a.load.mock.calls.at(-1)![0]).toEqual({ month: "2025-12", status: null });
    await act(async () => type("Status", "approved"));
    expect(a.load.mock.calls.at(-1)![0]).toEqual({ month: "2025-12", status: "approved" });
    await press("Next month");
    expect(a.load.mock.calls.at(-1)![0]).toEqual({ month: "2026-01", status: "approved" });
  });

  it("approves nothing while one of the chosen lines is not for this person to decide", async () => {
    start([line(1), line(2, { can_decide: false, can_settle: true, status: "approved" })]);
    await pick(1);
    expect(disabled("Approve")).toBe(false);
    await pick(2);
    expect(disabled("Approve")).toBe(true);
    expect(disabled("Reject")).toBe(true);
    expect(disabled("Mark settled")).toBe(true);
    // Taking the first one out again leaves only the approved line: it can be settled.
    await pick(1);
    expect(disabled("Mark settled")).toBe(false);
  });

  it("rejects with the reason, and stays open with the reason when that is refused", async () => {
    const a = start([line(1)]);
    a.decide.mockResolvedValueOnce(no("reason_required"));
    await pick(1);
    await press("Reject");
    const box = within(screen.getByRole("dialog", { name: "Reject promoter pay" }));
    type("Reason", "Not a new customer");
    await act(async () => fireEvent.click(box.getByRole("button", { name: "Reject" })));
    expect(box.getByRole("alert").textContent).toMatch(/Give a reason/);
    expect((screen.getByLabelText("Reason") as HTMLInputElement).value).toBe("Not a new customer");
    expect(a.load).not.toHaveBeenCalled();
    await act(async () => fireEvent.click(box.getByRole("button", { name: "Reject" })));
    expect(a.decide.mock.calls.at(-1)![0]).toEqual({
      ids: [id(1)],
      approve: false,
      reason: "Not a new customer",
    });
    expect(screen.queryByRole("dialog")).toBeNull();
    expect(screen.getByText("1 line changed.")).toBeTruthy();
    // The list is read again, and nothing stays chosen for the next press.
    expect(a.load).toHaveBeenCalledTimes(1);
    expect(disabled("Reject")).toBe(true);
  });

  it("marks approved lines settled with the note, and going back settles nothing", async () => {
    const a = start([line(1, { status: "approved", can_decide: false, can_settle: true })]);
    await pick(1);
    await press("Mark settled");
    await press("Back");
    expect(a.settle).not.toHaveBeenCalled();
    await press("Mark settled");
    type("Note (optional)", "Paid in cash");
    const box = within(screen.getByRole("dialog"));
    await act(async () => fireEvent.click(box.getByRole("button", { name: "Mark settled" })));
    // The total the person saw goes along, so a take-back made meanwhile is not missed (DL-6041).
    expect(a.settle.mock.calls[0]![0]).toEqual({
      ids: [id(1)],
      note: "Paid in cash",
      total: 200,
    });
    expect(a.decide).not.toHaveBeenCalled();
  });

  it("shows a promoter their own lines, and no card at all without any", () => {
    const { container, rerender } = render(
      <MyPromoterPayCard
        page={{ month: "2026-11", lines: [line(1, { amount: "1250.50", status: "settled" })] }}
        currency="INR"
      />,
    );
    expect(container.textContent).toMatch(/PD-000001.*Settled.*₹1,250\.50/);
    rerender(<MyPromoterPayCard page={{ month: "2026-11", lines: [] }} currency="INR" />);
    expect(container.textContent).toBe("");
  });
});

describe("the reward amounts and the promoters list", () => {
  const settings: ReferralSettings = {
    is_referrals_on: true,
    referrer_reward_points: "100.00",
    new_customer_reward: "points",
    new_customer_reward_points: "50.00",
    new_customer_voucher_id: null,
    promoter_pay_amount: "200.00",
  };
  const outside = {
    id: id(5),
    is_staff: false,
    staff_id: null,
    name: "Ravi",
    mobile: "+919811111111",
    is_active: true,
    referrals: 1,
  };
  const staff = { ...outside, id: id(6), is_staff: true, staff_id: id(7), name: "Asha" };
  const start = (canEdit = true, promoters: (typeof outside | typeof staff)[] = []) => {
    const a = { save: door(settings), savePromoter: door(outside) };
    render(
      <ReferralSettingsScreen
        countryCode="+91"
        settings={settings}
        promoters={{ promoters: promoters as never, staff: [{ id: id(8), name: "Binu" }] }}
        vouchers={[]}
        isLoyaltyOn={false}
        currency="INR"
        canEdit={canEdit}
        actions={a as never}
      />,
    );
    return a;
  };

  it("saves the amounts as they are typed", async () => {
    const a = start();
    type(/^Points to the referring customer/, "120");
    type(/^Points to the new customer/, "60");
    type(/^Promoter pay per new customer/, "250.50");
    await press("Save referral settings");
    expect(a.save.mock.calls[0]![0]).toEqual({
      isOn: true,
      referrerPoints: "120",
      newCustomerReward: "points",
      newCustomerPoints: "60",
      newCustomerVoucherId: null,
      promoterPay: "250.50",
    });
  });

  it("does not send the points of a reward that was switched to none", async () => {
    const a = start();
    await press("None");
    await press("Save referral settings");
    expect(a.save.mock.calls[0]![0]).toMatchObject({
      newCustomerReward: "none",
      newCustomerPoints: "",
    });
  });

  it("adds an outside person, keeping what was typed when they are refused", async () => {
    const a = start();
    a.savePromoter.mockResolvedValueOnce(no("promoter_exists"));
    const name = () => screen.getByLabelText("Name") as HTMLInputElement;
    type("Name", "Meera");
    type("Mobile number", "9822222202");
    await press("Add outside promoter");
    expect(screen.getByRole("alert").textContent).toMatch(/already a promoter/);
    expect(name().value).toBe("Meera");
    await press("Add outside promoter");
    expect(a.savePromoter.mock.calls.at(-1)![0]).toEqual({
      name: "Meera",
      mobile: "+919822222202",
    });
    expect(name().value).toBe("");
  });

  it("adds a staff member only once one is chosen", async () => {
    const a = start();
    const add = () => screen.getByRole("button", { name: "Add staff promoter" });
    expect((add() as HTMLButtonElement).disabled).toBe(true);
    type("Or a staff member", id(8));
    await act(async () => fireEvent.click(add()));
    expect(a.savePromoter.mock.calls[0]![0]).toEqual({ staffId: id(8) });
    expect((screen.getByLabelText("Or a staff member") as HTMLSelectElement).value).toBe("");
  });

  it("switches a promoter off without changing who they are", async () => {
    const a = start(true, [outside, staff]);
    const flip = (name: string) =>
      act(async () =>
        fireEvent.click(screen.getByRole("switch", { name: `Promoter ${name} active` })),
      );
    await flip("Ravi");
    await flip("Asha");
    expect(a.savePromoter.mock.calls.map((c) => c[0])).toEqual([
      { id: id(5), name: "Ravi", mobile: "+919811111111", isActive: false },
      { id: id(6), staffId: id(7), isActive: false },
    ]);
  });

  it("changes nothing for somebody who may only look", () => {
    start(false, [outside]);
    expect(
      screen.getByText("Only people who manage loyalty settings can change these."),
    ).toBeTruthy();
    expect(screen.queryByRole("button", { name: "Save referral settings" })).toBeNull();
    expect(screen.queryByRole("button", { name: "Add outside promoter" })).toBeNull();
    for (const s of screen.getAllByRole("switch"))
      expect((s as HTMLButtonElement).disabled).toBe(true);
    for (const box of [
      /^Points to the referring customer/,
      /^Points to the new customer/,
      /^Promoter pay per new customer/,
    ])
      expect((screen.getByLabelText(box) as HTMLInputElement).disabled).toBe(true);
    expect(screen.getByRole("button", { name: "None" }).matches(":disabled")).toBe(true);
  });
});

describe("who referred the customer", () => {
  const waiting: JobReferral = {
    is_referrals_on: true,
    can_record: false,
    can_cancel: true,
    referral: {
      id: id(9),
      status: "waiting",
      kind: "customer",
      name: "Old Customer",
      rewarded_at: null,
      rewarded_job_number: null,
      cancel_reason: null,
    },
  };
  const start = (data: JobReferral, matches: unknown[] = []) => {
    const a = { find: vi.fn(async () => matches), record: door(), cancel: door() };
    render(<ReferralJobCard countryCode="+91" jobId={id(1)} data={data} actions={a as never} />);
    return a;
  };

  it("says that a waiting one is paid later, and why a cancelled one never is", () => {
    const referral = waiting.referral!;
    start(waiting);
    expect(document.body.textContent).toMatch(/when this customer's first \S+ is Completed/i);
    cleanup();
    start({
      ...waiting,
      can_cancel: false,
      referral: { ...referral, status: "cancelled", cancel_reason: "Same household" },
    });
    expect(screen.getByText("Same household")).toBeTruthy();
    expect(screen.queryByRole("button", { name: "Cancel this referral" })).toBeNull();
  });

  it("cancels with a reason, and going back cancels nothing", async () => {
    const a = start(waiting);
    await press("Cancel this referral");
    await press("Back");
    expect(a.cancel).not.toHaveBeenCalled();
    a.cancel.mockResolvedValueOnce(no("referral_not_waiting"));
    await press("Cancel this referral");
    type("Why is it cancelled?", "Typed by mistake");
    await press("Cancel referral");
    expect(screen.getByRole("alert").textContent).toMatch(/still waiting can be cancelled/);
    expect(screen.getByLabelText("Why is it cancelled?")).toBeTruthy();
    await press("Cancel referral");
    expect(a.cancel.mock.calls.at(-1)![0]).toEqual({
      referralId: id(9),
      reason: "Typed by mistake",
    });
    expect(screen.queryByLabelText("Why is it cancelled?")).toBeNull();
  });

  it("two people with one number: nobody is taken until one is tapped", async () => {
    const a = start({ ...waiting, can_record: true, referral: null }, [
      { kind: "customer", id: id(3), name: "Old Customer" },
      { kind: "promoter", id: id(5), name: "" },
    ]);
    await press("Add who referred this customer");
    type("Referred by: mobile number", "9822222202");
    await act(async () =>
      fireEvent.keyDown(screen.getByLabelText("Referred by: mobile number"), { key: "Enter" }),
    );
    expect(a.find).toHaveBeenCalledTimes(1);
    const save = () => screen.getByRole("button", { name: "Save referral" }) as HTMLButtonElement;
    expect(save().disabled).toBe(true);
    fireEvent.click(screen.getByRole("button", { name: /No name saved/ }));
    await act(async () => fireEvent.click(save()));
    expect(a.record.mock.calls[0]![0]).toEqual({
      jobId: id(1),
      kind: "promoter",
      referrerId: id(5),
    });
  });

  it("a changed number forgets who was found with the old one", async () => {
    start({ ...waiting, can_record: true, referral: null }, [
      { kind: "customer", id: id(3), name: "Old Customer" },
    ]);
    await press("Add who referred this customer");
    type("Referred by: mobile number", "9822222202");
    await press("Find");
    const save = () => screen.getByRole("button", { name: "Save referral" }) as HTMLButtonElement;
    expect(save().disabled).toBe(false);
    type("Referred by: mobile number", "9822222203");
    expect(save().disabled).toBe(true);
    expect(screen.queryByText("Old Customer")).toBeNull();
    await press("Back");
    expect(screen.getByRole("button", { name: "Add who referred this customer" })).toBeTruthy();
  });
});
