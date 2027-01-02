import { describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen, within } from "@testing-library/react";
import { ProfileEditor, type ProfileEditorActions } from "./components/ProfileEditor";
import { PayoutsScreen, type PayoutsActions } from "./components/PayoutsScreen";
import { DriverPayJobCard, type JobCardActions } from "./components/DriverPayJobCard";
import type { JobDriverPay, PayoutLine, PayoutsPage, ProfileDraft, RuleDraft } from "./model";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));

// How a driver's pay is set up, changed and corrected: only the figures of the chosen kind of rule
// are sent, a changed amount always carries a reason, and tips name who holds the money.

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const ok = <T,>(data: T) => ({ ok: true as const, data });
const press = (name: string | RegExp, i = 0) =>
  act(async () => {
    fireEvent.click(screen.getAllByRole("button", { name })[i]!);
  });
const type = (label: string | RegExp, value: string, i = 0) =>
  fireEvent.change(screen.getAllByLabelText(label)[i]!, { target: { value } });
const flip = (name: string | RegExp) => fireEvent.click(screen.getByRole("switch", { name }));
const said = () => screen.getByRole("alert").textContent;

const values = {
  amount: "",
  percent: "",
  minimum_amount: "",
  included_km: "",
  per_km_amount: "",
  from_km: "",
  to_km: "",
  from_value: "",
  to_value: "",
};
const flat: RuleDraft = {
  key: "a",
  rule_type: "flat_per_delivery",
  pays: "amount",
  values: { ...values, amount: "40" },
};
const draft = (over: Partial<ProfileDraft> = {}): ProfileDraft => ({
  profile_id: null,
  name: "Bikes",
  is_tips_pass_through: false,
  is_full_time: false,
  rules: [flat],
  ...over,
});
const edit = (d = draft(), over: Partial<ProfileEditorActions> = {}) => {
  const actions = {
    save: vi.fn<(sent: Record<string, unknown>) => unknown>(async () => ok({ profile_id: id(1) })),
    preview: vi.fn(),
    ...over,
  };
  const onClose = vi.fn();
  render(<ProfileEditor initial={d} currency="INR" actions={actions as never} onClose={onClose} />);
  return { ...actions, onClose };
};
const saved = (a: { save: unknown }) =>
  vi.mocked(a.save as (sent: unknown) => unknown).mock.calls[0]![0];

describe("a payment profile", () => {
  it("sends only the figures of the kind of rule that is chosen", async () => {
    const a = edit();
    type("Rule type", "order_value_band");
    await press("A percent of the order");
    type(/^From order value/, "1,000");
    type(/^Percent/, "5");
    await press("Save profile");
    // The 40 typed for the flat rule stays behind.
    expect(saved(a)).toMatchObject({
      name: "Bikes",
      rules: [{ rule_type: "order_value_band", from_value: "1000", percent: "5" }],
    });
    expect(a.onClose).toHaveBeenCalledWith(true);
  });

  it("adds rules together, and one can be taken away while another stays", async () => {
    const a = edit();
    expect(screen.queryByRole("button", { name: /Remove rule/ })).toBeNull();
    await press("Add a rule");
    type("Rule type", "delivery_fee_share", 1);
    type(/^Percent/, "50");
    await press("Remove rule 1");
    flip(/Tips go to the driver/);
    flip(/Full-time driver/);
    type(/^Profile name/, "  Vans ");
    await press("Save profile");
    expect(saved(a)).toMatchObject({
      name: "Vans",
      is_tips_pass_through: true,
      is_full_time: true,
      rules: [{ rule_type: "delivery_fee_share", percent: "50" }],
    });
  });

  it("is neither saved nor previewed with a figure that is no number", async () => {
    const a = edit();
    type(/^Amount/, "forty");
    await press("Save profile");
    expect(said()).toMatch(/Type numbers with at most two decimals/);
    await press("Show payout");
    expect(screen.getAllByRole("alert")).toHaveLength(2);
    expect(a.save).not.toHaveBeenCalled();
    expect(a.preview).not.toHaveBeenCalled();
    await press("Cancel");
    expect(a.onClose).toHaveBeenCalledWith(false);
  });

  it("stays open with the reason when the database refuses it", async () => {
    const a = edit(draft(), {
      save: vi.fn(async () => ({ ok: false as const, errors: ["name_taken" as const] })),
    });
    await press("Save profile");
    expect(said()).toBe("Another profile has this name.");
    expect(a.onClose).not.toHaveBeenCalled();
  });

  it("shows what a delivery would pay before the profile has a name", async () => {
    const preview = vi.fn<(sent: unknown) => unknown>(async () =>
      ok({
        amount: 40,
        parts: [{ rule_type: "flat_per_delivery" as const, amount: 40 }],
        distance_km: null,
        is_distance_known: false,
        order_value: 900,
        delivery_fee: 60,
        tip_amount: 10,
        payout_amount: 50,
      }),
    );
    edit(draft({ name: "", is_tips_pass_through: true }), { preview: preview as never });
    type("Order value", "900");
    type(/^Delivery fee the customer paid/, "60");
    type("Tip", "10");
    await press("Show payout");
    expect(preview.mock.calls[0]![0]).toEqual({
      rules: [{ rule_type: "flat_per_delivery", amount: "40" }],
      tipsPassThrough: true,
      distance: "",
      orderValue: "900",
      deliveryFee: "60",
      tip: "10",
    });
    const shown = screen.getByRole("status").textContent;
    expect(shown).toMatch(/Payout: ₹50\.00/);
    expect(shown).toMatch(/Tip: ₹10\.00/);
  });
});

const line = (over: Partial<PayoutLine> = {}): PayoutLine =>
  ({
    id: id(20),
    line_kind: "payout",
    status: "calculated",
    branch_id: id(90),
    branch_name: "Main",
    staff_id: null,
    external_driver_id: id(80),
    driver_name: "Ravi",
    is_external: true,
    profile_name: "Bikes",
    job_numbers: ["LS-000001"],
    first_job_id: id(101),
    calculated_amount: 100,
    override_amount: null,
    override_reason: null,
    tip_amount: 0,
    payout_amount: 100,
    distance_km: 4,
    is_distance_known: true,
    order_value: 500,
    delivery_fee: 0,
    parts: [],
    correction_kind: null,
    is_full_time: false,
    corrects_payout_id: null,
    reason: null,
    is_driver_changed: false,
    business_date: "2026-11-23",
    created_at: "2026-11-23T10:00:00Z",
    approved_at: null,
    approved_by_name: null,
    settled_at: null,
    settled_by_name: null,
    can_settle: true,
    can_override: true,
    ...over,
  }) as PayoutLine;

describe("driver payouts", () => {
  const page = (over: Partial<PayoutsPage> = {}): PayoutsPage => ({
    can_settle: true,
    can_assign: true,
    branches: [
      { id: id(90), name: "Main" },
      { id: id(91), name: "North" },
    ],
    lines: [line(), line({ id: id(21), driver_name: "Biju" })],
    ...over,
  });
  const none = { status: null, branchId: null, from: null, to: null };
  const show = (initial: PayoutsPage | null, over: Partial<PayoutsActions> = {}) => {
    const actions = {
      load: vi.fn(async () => page()),
      approve: vi.fn(async () => ok({ count: 1 })),
      settle: vi.fn(async () => ok({ count: 1 })),
      override: vi.fn(async () => ok({ id: id(20) })),
      correct: vi.fn(async () => ok({ id: id(22) })),
      ...over,
    };
    render(
      <PayoutsScreen initial={initial} initialFilters={none} currency="INR" actions={actions} />,
    );
    return actions;
  };

  it("are shown to nobody without the right", () => {
    show(null);
    expect(screen.getByText("You cannot see driver payouts.")).toBeTruthy();
    expect(screen.queryByText("Ravi")).toBeNull();
  });

  it("approves the chosen line only, and one that was unchosen again is left out", async () => {
    const a = show(page());
    const rows = () => screen.getAllByRole("switch", { name: /Select row/i });
    fireEvent.click(rows()[0]!);
    fireEvent.click(rows()[1]!);
    fireEvent.click(rows()[0]!);
    await press("Approve (1)");
    expect(a.approve).toHaveBeenCalledWith([id(21)], expect.any(String));
    expect(screen.getByRole("status").textContent).toBe("1 line updated.");
    // The list was read again and nothing stays chosen.
    expect(a.load).toHaveBeenCalledOnce();
    expect(screen.getByText("0 selected")).toBeTruthy();
  });

  it("chooses all at once without the lines that are paid or not this person's to pay", async () => {
    const a = show(
      page({
        lines: [
          line({ status: "approved" }),
          line({ id: id(21), driver_name: "Biju", status: "settled" }),
          line({ id: id(22), driver_name: "Chandran", can_settle: false }),
        ],
      }),
    );
    fireEvent.click(screen.getByRole("switch", { name: /Select all/i }));
    expect(screen.getAllByText("1 selected").length).toBeGreaterThan(0);
    expect(screen.queryByText("2 selected")).toBeNull();
    // An approved line has nothing left to approve.
    expect(screen.getByRole("button", { name: /^Approve \(0\)/ })).toHaveProperty("disabled", true);
    expect(a.approve).not.toHaveBeenCalled();
  });

  it("corrects a paid line only with an amount and a reason", async () => {
    const a = show(page({ lines: [line({ status: "settled" })] }));
    await press("Add correction");
    const save = () => within(screen.getByRole("dialog")).getByRole("button", { name: "Save" });
    expect(save()).toHaveProperty("disabled", true);
    type(/Amount/, "25");
    expect(save()).toHaveProperty("disabled", true);
    type(/Reason/, " ");
    expect(save()).toHaveProperty("disabled", true);
    type(/Reason/, "Second trip");
    await act(async () => fireEvent.click(save()));
    expect(a.correct).toHaveBeenCalledWith({
      payoutId: id(20),
      direction: "plus",
      amount: "25",
      reason: "Second trip",
      requestKey: expect.any(String),
    });
  });

  it("adds each filter to the ones before, and keeps the rows when no answer comes", async () => {
    const load = vi.fn(async () => page({ lines: [line({ driver_name: "Only one" })] }));
    show(page(), { load });
    await act(async () => type("Branch", id(91)));
    await act(async () => type("From", "2026-11-01"));
    load.mockRejectedValueOnce(new TypeError("Failed to fetch"));
    await act(async () => type("To", "2026-11-30"));
    expect(load.mock.calls.map((c) => (c as unknown[])[0])).toEqual([
      { ...none, branchId: id(91) },
      { ...none, branchId: id(91), from: "2026-11-01" },
      { ...none, branchId: id(91), from: "2026-11-01", to: "2026-11-30" },
    ]);
    expect(screen.getByText("Only one")).toBeTruthy();
    // The filter that got no answer does not pretend to hold.
    expect(screen.getByLabelText("To")).toHaveProperty("value", "");
  });

  it("opens the next change empty, so one driver's amount is never saved for another", async () => {
    const a = show(page());
    await press("Change amount");
    type(/New amount/, "120");
    type(/Reason/, "Long wait");
    await press("Cancel");
    await press("Change amount", 1);
    expect(screen.getByLabelText(/New amount/)).toHaveProperty("value", "");
    expect(within(screen.getByRole("dialog")).getByRole("button", { name: "Save" })).toHaveProperty(
      "disabled",
      true,
    );
    expect(a.override).not.toHaveBeenCalled();
  });
});

describe("driver pay on the order", () => {
  const job = (over: Partial<JobDriverPay> = {}): JobDriverPay => ({
    job_id: id(101),
    can_record_tip: true,
    tips_total: 0,
    tips: [],
    modes: [
      { id: id(50), name: "Cash", is_cash_like: true },
      { id: id(51), name: "UPI", is_cash_like: false },
    ],
    collectors: [
      { staff_id: id(60), name: "Anu", is_me: true },
      { staff_id: id(61), name: "Bala", is_me: false },
    ],
    external_driver: null,
    lines: [line()],
    ...over,
  });
  const show = (data: JobDriverPay, over: Partial<JobCardActions> = {}) => {
    const actions = {
      recordTip: vi.fn(async () => ok({ id: id(9) })),
      override: vi.fn(async () => ok({ id: id(20) })),
      enter: vi.fn(),
      ...over,
    };
    render(<DriverPayJobCard data={data} currency="INR" actions={actions} />);
    return actions;
  };

  it("a tip carries its mode, its reference and the person who holds it", async () => {
    const a = show(job());
    await press("Add tip");
    type(/^Amount/, "20");
    type(/^Paid by/, id(51));
    type(/Who has the money/, `s:${id(61)}`);
    type(/^Reference/, "U-9");
    await press("Save tip");
    expect(a.recordTip).toHaveBeenCalledWith(
      expect.objectContaining({
        modeId: id(51),
        reference: "U-9",
        collectedByStaffId: id(61),
        collectedByDriverId: null,
      }),
    );
    expect(screen.queryByRole("dialog")).toBeNull();
  });

  it("a tip that was refused stays on the screen with the reason", async () => {
    show(job(), {
      recordTip: vi.fn(async () => ({ ok: false as const, errors: ["job_ended" as const] })),
    });
    await press("Add tip");
    type(/^Amount/, "20");
    await press("Save tip");
    expect(said()).toMatch(/only on a job that went out/);
    expect(screen.getByLabelText(/^Amount/)).toHaveProperty("value", "20");
  });

  it("shows a corrected tip as a correction, with who held it and why", () => {
    show(
      job({
        tips_total: 0,
        tips: [
          {
            id: id(30),
            mode_name: "Cash",
            signed_amount: 20,
            corrects_payment_id: null,
            collected_by_name: "Bala",
            reference: null,
            reason: null,
          },
          {
            id: id(31),
            mode_name: "Cash",
            signed_amount: -20,
            corrects_payment_id: id(30),
            collected_by_name: "Bala",
            reference: null,
            reason: "Typed twice",
          },
        ] as unknown as JobDriverPay["tips"],
      }),
    );
    const rows = screen.getAllByRole("listitem").map((r) => r.textContent);
    expect(rows[0]).toBe("Cash₹20.00Held by Bala");
    expect(rows[1]).toMatch(/^Tip correction[-−]₹20\.00Held by Bala · Typed twice$/);
  });

  it("the amount is changed with a reason, before it is approved and never after", async () => {
    const a = show(job());
    await press("Change amount");
    expect(screen.getByText(/worked out ₹100\.00/)).toBeTruthy();
    const save = within(screen.getByRole("dialog")).getByRole("button", { name: "Save" });
    type(/New amount/, "120");
    expect(save).toHaveProperty("disabled", true);
    type(/Reason/, "Long wait");
    await act(async () => void fireEvent.click(save));
    expect(a.override).toHaveBeenCalledWith(
      { payoutId: id(20), amount: "120", reason: "Long wait" },
      expect.any(String),
    );
    expect(screen.queryByRole("dialog")).toBeNull();
  });
  it.each([
    ["approved", { status: "approved" }],
    ["a correction", { line_kind: "correction" }],
    ["somebody else's to change", { can_override: false }],
  ])("no change is offered on a line that is %s", (_name, over) => {
    show(job({ lines: [line(over as Partial<PayoutLine>)] }));
    expect(screen.queryByRole("button", { name: "Change amount" })).toBeNull();
  });
});
