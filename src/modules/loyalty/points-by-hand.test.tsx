import { beforeEach, describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen, within } from "@testing-library/react";
import { PointsJobCard, type PointsJobActions } from "./ui/PointsJobCard";
import { PointsCard } from "./ui/PointsCard";
import type { PointsCustomer, PointsForJob } from "./model";

const refresh = vi.fn();
vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh }) }));
beforeEach(() => refresh.mockClear());

// Points given back, taken away and corrected by a person: always with a reason, never more than
// there is, and a refusal of the database is said in words.

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
type Ready = Extract<PointsForJob, { may_use: true }>;
const job = (over: Partial<Ready> = {}): PointsForJob => ({
  is_on: true,
  may_use: true,
  available: 70,
  min_redeem: 0,
  can_send_code: true,
  is_manager: false,
  is_number_pending: false,
  mobile_masked: "91987•••••10",
  lines: [],
  ...over,
});
const yes = <T,>(data: T) =>
  vi.fn<(sent: unknown) => Promise<{ ok: true; data: T }>>(async () => ({ ok: true, data }));
const no = (key: string) => vi.fn(async () => ({ ok: false as const, errors: [key] })) as never;
const show = (data: PointsForJob, over: Partial<PointsJobActions> = {}, due = 40, open = true) => {
  const actions = {
    sendCode: yes({ otpId: id(5) }),
    redeem: yes({ id: id(6), points: 40, left: 30 }),
    giveBack: null,
    advance: null,
    ...over,
  };
  render(<PointsJobCard jobId={id(1)} data={data} due={due} open={open} actions={actions} />);
  return actions;
};
const press = (name: string | RegExp) =>
  act(async () => {
    fireEvent.click(screen.getByRole("button", { name }));
  });
const type = (label: string | RegExp, value: string) =>
  fireEvent.change(screen.getByLabelText(label), { target: { value } });
const said = () => screen.getByRole("alert").textContent;
const lines = [
  { id: id(20), amount: 50, left: 30 },
  { id: id(21), amount: 10, left: 0 },
] as Ready["lines"];

describe("points given back on an order", () => {
  it("are offered to nobody without the right to correct", () => {
    show(job({ lines }));
    expect(screen.queryByRole("button", { name: "Give points back" })).toBeNull();
  });

  it("start at what is left of the line; a line with nothing left offers nothing", async () => {
    const giveBack = yes({});
    show(job({ lines }), { giveBack });
    expect(screen.getAllByRole("listitem")).toHaveLength(2);
    // One button for two lines: the second has been given back whole.
    await press("Give points back");
    const form = within(screen.getByRole("form", { name: "Give points back" }));
    expect(form.getByLabelText("Points")).toHaveProperty("value", "30");
    fireEvent.change(form.getByLabelText("Reason"), { target: { value: "Order was wrong" } });
    fireEvent.submit(screen.getByRole("form", { name: "Give points back" }));
    await act(async () => {});
    expect(giveBack).toHaveBeenCalledWith(
      expect.objectContaining({ paymentId: id(20), points: "30", reason: "Order was wrong" }),
    );
    expect(refresh).toHaveBeenCalledOnce();
    expect(screen.queryByRole("form", { name: "Give points back" })).toBeNull();
  });

  it("need a number above zero and a reason before anything is sent", async () => {
    const giveBack = yes({});
    show(job({ lines }), { giveBack });
    await press("Give points back");
    const form = screen.getByRole("form", { name: "Give points back" });
    fireEvent.change(within(form).getByLabelText("Points"), { target: { value: "0" } });
    fireEvent.change(within(form).getByLabelText("Reason"), { target: { value: "   " } });
    fireEvent.submit(form);
    expect(within(form).getByRole("alert").textContent).toMatch(
      /number above zero.*Give the reason/,
    );
    expect(giveBack).not.toHaveBeenCalled();
    fireEvent.click(within(form).getByRole("button", { name: "Cancel" }));
    expect(screen.queryByRole("form", { name: "Give points back" })).toBeNull();
  });

  it("stay on the form when the database refuses", async () => {
    show(job({ lines }), { giveBack: no("more_than_paid") });
    await press("Give points back");
    const form = screen.getByRole("form", { name: "Give points back" });
    fireEvent.change(within(form).getByLabelText("Reason"), { target: { value: "Wrong" } });
    fireEvent.submit(form);
    await act(async () => {});
    expect(within(form).getByRole("alert").textContent).toBe("This is more than was paid.");
    expect(refresh).not.toHaveBeenCalled();
  });
});

describe("an advance given back as points", () => {
  it("is never more than was paid above the bill, and needs a reason", async () => {
    const advance = yes({ points: 200 });
    show(job({ available: 0 }), { advance }, -200, false);
    await press("Give it back as points");
    type(/Points/, "201");
    await press("Give as points");
    expect(said()).toMatch(/more than was paid.*Give the reason/);
    type(/Points/, "abc");
    await press("Give as points");
    expect(said()).toMatch(/number above zero/);
    expect(advance).not.toHaveBeenCalled();
    await press("Cancel");
    expect(screen.getByRole("button", { name: "Give it back as points" })).toBeTruthy();
  });

  it("is not offered while the order is open, nor to somebody without the right", () => {
    show(job(), { advance: yes({ points: 1 }) }, -200, true);
    show(job(), {}, -200, false);
    expect(screen.queryByRole("button", { name: "Give it back as points" })).toBeNull();
  });
});

describe("the customer's code", () => {
  const withCode = async (over: Partial<PointsJobActions>) => {
    const a = show(job(), over);
    await press("Send code to customer");
    return a;
  };

  it("must be six digits, and more points than the customer has are refused at once", async () => {
    const redeem = yes({ id: id(6), points: 40, left: 30 });
    show(job({ min_redeem: 20 }), { redeem }, 100);
    await press("Send code to customer");
    type(/Customer's code/, "12a45");
    expect(screen.getByLabelText(/Customer's code/)).toHaveProperty("value", "1245");
    type(/Points to use/, "71");
    await press("Use points");
    expect(said()).toMatch(/does not have that many points.*6-digit code/);
    type(/Customer's code/, "123456");
    type(/Points to use/, "19.99");
    await press("Use points");
    expect(said()).toMatch(/below the minimum/);
    expect(redeem).not.toHaveBeenCalled();
  });

  it("may be typed again when it was wrong", async () => {
    await withCode({ redeem: no("points_code_wrong") });
    type(/Customer's code/, "123456");
    await press("Use points");
    expect(said()).toMatch(/not right/);
    expect(screen.getByLabelText(/Customer's code/)).toBeTruthy();
    expect(refresh).not.toHaveBeenCalled();
  });

  it.each([
    ["points_code_expired", 0],
    ["points_code_too_many_tries", 0],
    ["points_code_used", 1],
  ])("has to be sent anew after %s", async (key, looksAgain) => {
    await withCode({ redeem: no(key) });
    type(/Customer's code/, "123456");
    await press("Use points");
    expect(screen.queryByLabelText(/Customer's code/)).toBeNull();
    expect(screen.getByRole("button", { name: "Send code to customer" })).toBeTruthy();
    // A used code means the points may already be on the bill: the page looks again.
    expect(refresh).toHaveBeenCalledTimes(looksAgain);
  });

  it("is not asked for when it could not be sent", async () => {
    await withCode({ sendCode: no("otp_too_many") });
    expect(said()).toMatch(/Too many codes/);
    expect(screen.queryByLabelText(/Customer's code/)).toBeNull();
  });

  it("is never sent to a number that is still missing", () => {
    show(job({ is_number_pending: true }));
    expect(screen.getByText(/Add the customer's mobile number/)).toBeTruthy();
    expect(screen.queryByRole("button", { name: "Send code to customer" })).toBeNull();
  });
});

describe("the customer's points", () => {
  const customer = (over: Partial<PointsCustomer> = {}): PointsCustomer => ({
    balance: 70,
    available: 60,
    batches: [],
    expiring: null,
    entries: [],
    ...over,
  });
  const card = (data: PointsCustomer, correct: Parameters<typeof PointsCard>[0]["correct"]) =>
    render(
      <PointsCard
        customerId={id(2)}
        data={data}
        whatsAppMobile={null}
        correct={correct}
        remind={null}
      />,
    );

  it("are corrected by nobody without the right", () => {
    card(customer(), null);
    expect(screen.queryByRole("button", { name: "Add or take away points" })).toBeNull();
  });

  it("are taken away only with a number and a reason, and only once per press", async () => {
    const correct = yes({ balance: 50 });
    card(customer(), correct);
    await press("Add or take away points");
    await press("Save");
    expect(said()).toMatch(/number above zero.*Give the reason/);
    expect(correct).not.toHaveBeenCalled();
    await press("Take away points");
    type("Points", "20");
    type("Reason", "Given twice");
    await press("Save");
    expect(correct.mock.calls).toEqual([
      [
        expect.objectContaining({
          customerId: id(2),
          direction: "minus",
          points: "20",
          reason: "Given twice",
        }),
      ],
    ]);
    expect(refresh).toHaveBeenCalledOnce();
    // The next correction starts empty: nothing of the last one can be saved again by mistake.
    await press("Add or take away points");
    expect(screen.getByLabelText("Points")).toHaveProperty("value", "");
    expect(screen.getByLabelText("Reason")).toHaveProperty("value", "");
  });

  it("keep what was typed when the correction is refused", async () => {
    card(customer(), no("not_allowed"));
    await press("Add or take away points");
    type("Points", "20");
    type("Reason", "Given twice");
    await press("Save");
    expect(said()).toBe("You cannot do this.");
    expect(screen.getByLabelText("Points")).toHaveProperty("value", "20");
    await press("Cancel");
    expect(screen.queryByLabelText("Points")).toBeNull();
  });

  it("say when they are below zero, which batch never expires, and what an entry was for", () => {
    const { container } = card(
      customer({
        balance: -5,
        batches: [
          {
            id: id(30),
            kind: "earn",
            points: 9,
            left: 9,
            expires_on: null,
            created_at: "2026-11-01T10:00:00Z",
          },
          {
            id: id(31),
            kind: "earn",
            points: 4,
            left: -4,
            expires_on: "2027-01-31",
            created_at: "2026-11-01T10:00:00Z",
          },
        ] as PointsCustomer["batches"],
        entries: [
          {
            id: id(40),
            kind: "earn",
            points: 9,
            expires_on: null,
            reason: null,
            created_at: "2026-11-01T10:00:00Z",
            job_id: id(1),
            job_number: "LS-000001",
          },
          {
            id: id(41),
            kind: "correction",
            points: -14,
            expires_on: null,
            reason: "Given twice",
            created_at: "2026-11-02T10:00:00Z",
            job_id: null,
            job_number: null,
          },
        ] as PointsCustomer["entries"],
      }),
      null,
    );
    expect(screen.getByText(/Below zero/)).toBeTruthy();
    const rows = screen.getAllByRole("listitem").map((r) => r.textContent);
    expect(rows[0]).toMatch(/Never expire/i);
    expect(rows[1]).toMatch(/2027/);
    expect(rows[2]).toMatch(/LS-000001.*\+9$/);
    expect(rows[3]).toMatch(/Given twice.*[-−]14$/);
    expect(container.querySelectorAll(".pts-negative")).toHaveLength(3);
  });
});
