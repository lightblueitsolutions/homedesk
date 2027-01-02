import { describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen } from "@testing-library/react";
import { MyPromoterPayCard } from "./components/MyPromoterPayCard";
import { PromoterPayScreen, type PromoterPayActions } from "./components/PromoterPayScreen";
import { ReferralJobCard, type ReferralJobActions } from "./components/ReferralJobCard";
import {
  ReferralSettingsScreen,
  type ReferralSettingsActions,
} from "./components/ReferralSettingsScreen";
import {
  cleanMobile,
  cleanNumber,
  errorKeysFrom,
  shiftMonth,
  promoterPayout,
  totalsByStatus,
  type PromoterPayLine,
} from "./model";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const ok = <T,>(data: T) => ({ ok: true as const, data });
const banned = ["check", "box"].join("");
const noCheckbox = (c: HTMLElement) =>
  expect(c.querySelector(`input[type="${banned}"], [role="${banned}"]`)).toBeNull();

const line = (n: number, over: Partial<PromoterPayLine> = {}): PromoterPayLine => ({
  id: id(n),
  kind: "pay",
  promoter_id: id(200),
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

describe("referrals model", () => {
  it("reads typed numbers and mobiles", () => {
    expect(cleanNumber("1,000")).toBe("1000");
    expect(cleanNumber("")).toBe("");
    expect(cleanNumber("12.345")).toBeNull();
    expect(cleanMobile("+91 98765-43210")).toBe("+919876543210");
    expect(cleanMobile("98765 43210")).toBe("9876543210");
    expect(cleanMobile("123")).toBeNull();
  });
  it("turns refusals into known keys only", () => {
    expect(errorKeysFrom({ hint: "self_referral", code: "23514" })).toEqual(["self_referral"]);
    expect(errorKeysFrom({ hint: "something else", code: "42501" })).toEqual(["not_allowed"]);
    expect(errorKeysFrom({ hint: null, code: "P0002" })).toEqual(["not_found"]);
    expect(errorKeysFrom(null)).toEqual(["failed"]);
  });
  it("adds money in paise and moves months", () => {
    const t = totalsByStatus([
      line(1, { amount: "0.10" }),
      line(2, { amount: "0.20" }),
      line(3, { amount: "5", status: "settled" }),
      line(4, { amount: "7", status: "approved" }),
      line(5, { amount: "-3", status: "approved", kind: "take_back" }),
      line(6, { amount: "-3", status: "rejected", kind: "take_back" }),
    ]);
    expect(t.rejected).toBe(0);
    expect(t.pending_approval).toBe(0.3);
    expect(t.settled).toBe(5);
    expect(t.approved).toBe(7);
    expect(shiftMonth("2026-01", -1)).toBe("2025-12");
    expect(shiftMonth("2026-12", 1)).toBe("2027-01");
  });
});

describe("what a promoter is paid", () => {
  const back = (n: number, amount: string) => ({ promoter_id: id(n), promoter: "Ravi", amount });
  it("takes off what was paid for a cut sale, never below zero, each promoter alone", () => {
    const two = [line(1), line(2), line(3, { promoter_id: id(201), amount: "150.00" })];
    expect(promoterPayout(two, [])).toEqual({ total: 550, taken: 0 });
    expect(promoterPayout(two, [back(200, "50.10")])).toEqual({ total: 499.9, taken: 50.1 });
    expect(promoterPayout(two, [back(200, "900")])).toEqual({ total: 150, taken: 400 });
    expect(promoterPayout(two, [back(202, "900")])).toEqual({ total: 550, taken: 0 });
  });
  it("shows it before paying, sends the figure, and shows the new one when it changed", async () => {
    const settle = vi.fn(async () => ({
      ok: false as const,
      errors: ["payment_changed" as const],
    }));
    const page = (amount: string) => ({
      month: "2026-11",
      take_backs: [back(200, amount)],
      lines: [
        line(1, { status: "approved", can_decide: false, can_settle: true }),
        line(2, { kind: "take_back", amount: "-50.00", status: "approved", can_decide: false }),
      ],
    });
    render(
      <PromoterPayScreen
        initial={page("50.00")}
        currency="INR"
        actions={{ load: vi.fn(async () => page("80.00")), decide: vi.fn(), settle }}
      />,
    );
    expect(screen.getByText(/It comes off the next payment/)).toBeTruthy();
    expect(screen.getByText("Taken back: the sale was cut to zero.")).toBeTruthy();
    expect(screen.getAllByRole("switch")).toHaveLength(1);
    await act(async () => fireEvent.click(screen.getByRole("switch")));
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Mark settled" })));
    expect(screen.getByText(/^To pay: .*150.*50.* is taken off/)).toBeTruthy();
    const press = screen.getAllByRole("button", { name: "Mark settled" }).at(-1)!;
    await act(async () => fireEvent.click(press));
    expect(settle).toHaveBeenCalledWith({ ids: [id(1)], note: "", total: 150 }, expect.any(String));
    expect(await screen.findByText(/^To pay: .*120.*80.* is taken off/)).toBeTruthy();
    expect(screen.getAllByText(/What is to be paid has changed/).length).toBeGreaterThan(0);
  });
  it("tells a staff promoter on their own page", () => {
    render(
      <MyPromoterPayCard
        page={{ month: "2026-11", lines: [], take_backs: [back(200, "50.00")] }}
        currency="INR"
      />,
    );
    expect(screen.getByText(/^Comes off your next payment: .*50/)).toBeTruthy();
  });
});

describe("promoter pay screen", () => {
  const actions = (): PromoterPayActions => ({
    load: vi.fn(async () => ({ month: "2026-11", lines: [line(1)] })),
    decide: vi.fn(async () => ok({ count: 1 })),
    settle: vi.fn(async () => ok({ count: 1 })),
  });

  it("approves a selected line with a switch, never a tick box", async () => {
    const a = actions();
    const { container } = render(
      <PromoterPayScreen
        initial={{ month: "2026-11", lines: [line(1), line(2, { can_decide: false })] }}
        currency="INR"
        actions={a}
      />,
    );
    noCheckbox(container);
    expect(screen.getAllByRole("switch")).toHaveLength(1);
    const approve = screen.getByRole("button", { name: "Approve" });
    expect(approve).toHaveProperty("disabled", true);
    await act(async () => fireEvent.click(screen.getByRole("switch")));
    expect(approve).toHaveProperty("disabled", false);
    await act(async () => fireEvent.click(approve));
    expect(a.decide).toHaveBeenCalledWith({ ids: [id(1)], approve: true }, expect.any(String));
  });

  it("says so when the person cannot see promoter pay", () => {
    render(<PromoterPayScreen initial={null} currency="INR" actions={actions()} />);
    expect(screen.getByText("You cannot see promoter pay.")).toBeTruthy();
  });
});

describe("referral settings", () => {
  const actions = (): ReferralSettingsActions => ({
    save: vi.fn(async () =>
      ok({
        is_referrals_on: true,
        referrer_reward_points: "100",
        new_customer_reward: "none" as const,
        new_customer_reward_points: null,
        new_customer_voucher_id: null,
        promoter_pay_amount: "200",
      }),
    ),
    savePromoter: vi.fn(async () =>
      ok({
        id: id(5),
        is_staff: false,
        staff_id: null,
        name: "Ravi",
        mobile: "9811111111",
        is_active: true,
        referrals: 0,
      }),
    ),
  });

  it("saves the switch and amounts", async () => {
    const a = actions();
    const { container } = render(
      <ReferralSettingsScreen
        countryCode="+91"
        settings={{
          is_referrals_on: false,
          referrer_reward_points: "100.00",
          new_customer_reward: "none",
          new_customer_reward_points: null,
          new_customer_voucher_id: null,
          promoter_pay_amount: null,
        }}
        promoters={{ promoters: [], staff: [{ id: id(7), name: "Asha" }] }}
        vouchers={[]}
        isLoyaltyOn
        currency="INR"
        canEdit
        actions={a}
      />,
    );
    noCheckbox(container);
    await act(async () => fireEvent.click(screen.getByRole("switch", { name: "Referrals" })));
    await act(async () =>
      fireEvent.click(screen.getByRole("button", { name: "Save referral settings" })),
    );
    expect(a.save).toHaveBeenCalledWith(
      {
        isOn: true,
        referrerPoints: "100",
        newCustomerReward: "none",
        newCustomerPoints: "",
        newCustomerVoucherId: null,
        promoterPay: "",
      },
      expect.any(String),
    );
  });

  it("gives the new customer one of the company's vouchers (DL-1419)", async () => {
    const a = actions();
    render(
      <ReferralSettingsScreen
        countryCode="+91"
        settings={{
          is_referrals_on: true,
          referrer_reward_points: "100.00",
          new_customer_reward: "none",
          new_customer_reward_points: null,
          new_customer_voucher_id: null,
          promoter_pay_amount: null,
        }}
        promoters={{ promoters: [], staff: [] }}
        vouchers={[{ id: id(8), name: "Welcome 10% off" }]}
        isLoyaltyOn
        currency="INR"
        canEdit
        actions={a}
      />,
    );
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Voucher" })));
    await act(async () =>
      fireEvent.change(screen.getByLabelText("Voucher for the new customer"), {
        target: { value: id(8) },
      }),
    );
    await act(async () =>
      fireEvent.click(screen.getByRole("button", { name: "Save referral settings" })),
    );
    expect(a.save).toHaveBeenCalledWith(
      {
        isOn: true,
        referrerPoints: "100",
        newCustomerReward: "voucher",
        newCustomerPoints: "",
        newCustomerVoucherId: id(8),
        promoterPay: "",
      },
      expect.any(String),
    );
  });

  it("says so when the company has no vouchers yet", async () => {
    render(
      <ReferralSettingsScreen
        countryCode="+91"
        settings={{
          is_referrals_on: true,
          referrer_reward_points: "100.00",
          new_customer_reward: "voucher",
          new_customer_reward_points: null,
          new_customer_voucher_id: null,
          promoter_pay_amount: null,
        }}
        promoters={{ promoters: [], staff: [] }}
        vouchers={[]}
        isLoyaltyOn
        currency="INR"
        canEdit
        actions={actions()}
      />,
    );
    expect(screen.getByText(/There are no vouchers that can be given yet/)).toBeTruthy();
  });
});

describe("referral job card", () => {
  const actions = (): ReferralJobActions => ({
    find: vi.fn(async () => [{ kind: "customer" as const, id: id(3), name: "Old Customer" }]),
    record: vi.fn(async () => ok({ id: id(9), status: "waiting" })),
    cancel: vi.fn(async () => ok({ id: id(9) })),
  });

  it("finds the referrer by mobile and records it", async () => {
    const a = actions();
    render(
      <ReferralJobCard
        countryCode="+91"
        jobId={id(1)}
        data={{ is_referrals_on: true, can_record: true, can_cancel: false, referral: null }}
        actions={a}
      />,
    );
    await act(async () =>
      fireEvent.click(screen.getByRole("button", { name: "Add who referred this customer" })),
    );
    fireEvent.change(screen.getByLabelText("Referred by: mobile number"), {
      target: { value: "9822222202" },
    });
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Find" })));
    expect(screen.getByText("Old Customer")).toBeTruthy();
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Save referral" })));
    expect(a.record).toHaveBeenCalledWith(
      { jobId: id(1), kind: "customer", referrerId: id(3) },
      expect.any(String),
    );
  });

  it("says the name is hidden when the person may not see the referring customer", () => {
    render(
      <ReferralJobCard
        countryCode="+91"
        jobId={id(1)}
        data={{
          is_referrals_on: true,
          can_record: false,
          can_cancel: false,
          referral: {
            id: id(9),
            status: "waiting",
            kind: "customer",
            name: null,
            rewarded_at: null,
            rewarded_job_number: null,
            cancel_reason: null,
          },
        }}

        actions={actions()}
      />,
    );
    expect(screen.getByText("A customer (name hidden)")).toBeTruthy();
  });

  it("shows the voucher given with a rewarded referral", () => {
    render(
      <ReferralJobCard
        countryCode="+91"
        jobId={id(1)}
        data={{
          is_referrals_on: true,
          can_record: false,
          can_cancel: false,
          referral: {
            id: id(9),
            status: "rewarded",
            kind: "promoter",
            name: "Ravi",
            rewarded_at: "2026-12-01T06:00:00Z",
            rewarded_job_number: "PD-000123",
            voucher_name: "Welcome 10% off",
            cancel_reason: null,
          },
        }}

        actions={actions()}
      />,
    );
    expect(screen.getByText(/Voucher given: Welcome 10% off\./)).toBeTruthy();
  });

  it("says the voucher is taken back when the sale was cut to zero", () => {
    render(
      <ReferralJobCard
        countryCode="+91"
        jobId={id(1)}
        data={{
          is_referrals_on: true,
          can_record: false,
          can_cancel: false,
          referral: {
            id: id(9),
            status: "rewarded",
            kind: "promoter",
            name: "Ravi",
            rewarded_at: "2026-12-01T06:00:00Z",
            rewarded_job_number: "PD-000123",
            voucher_name: "Welcome 10% off",
            voucher_taken_back: true,
            cancel_reason: null,
          },
        }}

        actions={actions()}
      />,
    );
    expect(
      screen.getByText(
        /Voucher taken back: the sale was cut to zero\. Do not apply Welcome 10% off\./,
      ),
    ).toBeTruthy();
    expect(screen.queryByText(/Voucher given/)).toBeNull();
  });

  it("shows nothing when there is no referral and none can be added", () => {
    const { container } = render(
      <ReferralJobCard
        countryCode="+91"
        jobId={id(1)}
        data={{ is_referrals_on: false, can_record: false, can_cancel: false, referral: null }}
        actions={actions()}
      />,
    );
    expect(container.textContent).toBe("");
  });
});
