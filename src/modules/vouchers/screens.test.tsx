import { describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen } from "@testing-library/react";
import { VoucherJobCard } from "./ui/VoucherJobCard";
import { VoucherScreen } from "./ui/VoucherScreen";
import { VipCard } from "./ui/Vip";
import { GiftsCard } from "./ui/Gifts";
import type { VoucherGift, VoucherRow, VouchersForJob } from "./model";
import { toast, Toaster } from "@/core/ui";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const banned = ["check", "box"].join("");
const noCheckbox = (c: HTMLElement) =>
  expect(c.querySelector(`input[type="${banned}"], [role="${banned}"]`)).toBeNull();

const forJob = (over: Partial<VouchersForJob> = {}): VouchersForJob => ({
  is_open: true,
  is_vip: false,
  delivery_fee: 0,
  points_block: false,
  use: null,
  gifts: [],
  has_code_vouchers: true,
  vouchers: [
    {
      id: id(2),
      name: "Flat 300",
      kind: "flat_off",
      value: 300,
      max_discount: null,
      min_invoice: 0,
      audience: "everyone",
      valid_to: "2026-12-31T15:30:00Z",
      is_flash: false,
      time_to: null,
      budget_left: 700,
      is_automatic: false,
    },
    {
      id: id(3),
      name: "Weekend 10%",
      kind: "percent_off",
      value: 10,
      max_discount: 50,
      min_invoice: 0,
      audience: "everyone",
      valid_to: "2026-12-31T15:30:00Z",
      is_flash: true,
      time_to: "19:00:00",
      budget_left: null,
      is_automatic: true,
    },
  ],
  ...over,
});

const gift = (over: Partial<VoucherGift> = {}): VoucherGift => ({
  voucher_id: id(2),
  name: "Flat 300",
  kind: "flat_off",
  value: 300,
  max_discount: null,
  min_invoice: 0,
  valid_to: "2026-12-31T15:30:00Z",
  code: null,
  reason: "late",
  given_at: "2026-12-01T06:00:00Z",
  job_id: id(9),
  job_number: "PD-000009",
  no_contact: false,
  ...over,
});

describe("vouchers a customer was given (DL-6419)", () => {
  const card = (data: VouchersForJob, whatsApp: string | null = "919876543210") =>
    render(
      <VoucherJobCard
        jobId={id(1)}
        data={data}
        currency="INR"
        whatsApp={whatsApp}
        actions={{ apply: vi.fn(), remove: vi.fn() }}
      />,
    );
  const picked = () => (screen.getByRole("combobox") as HTMLSelectElement).value;
  const noAuto = forJob().vouchers.map((v) => ({ ...v, is_automatic: false }));

  it("chooses the given voucher on the next order, and says why", () => {
    const { container } = card(forJob({ vouchers: noAuto, gifts: [gift()] }));
    expect(container.textContent).toMatch(/was given Flat 300 for the late delivery of PD-000009/);
    expect(picked()).toBe(id(2));
  });

  it("fills in the code of a voucher that needs one", () => {
    card(forJob({ vouchers: noAuto, gifts: [gift({ voucher_id: id(4), code: "LATE50" })] }));
    expect((screen.getByLabelText(/customer's code/) as HTMLInputElement).value).toBe("LATE50");
  });

  it("leaves an automatic voucher chosen", () => {
    card(forJob({ gifts: [gift({ code: "LATE50" })] }));
    expect(picked()).toBe(id(3));
    expect((screen.getByLabelText(/customer's code/) as HTMLInputElement).value).toBe("");
  });

  it("tells the customer on WhatsApp once the order that gave it is finished", () => {
    const closed = { is_open: false, vouchers: [], has_code_vouchers: false };
    const { container } = card(
      forJob({ ...closed, gifts: [gift({ code: "LATE50", min_invoice: 500 })] }),
    );
    const link = screen.getByRole("link", { name: "Tell the customer on WhatsApp" });
    expect(decodeURIComponent(link.getAttribute("href") ?? "")).toMatch(
      /^https:\/\/wa\.me\/919876543210\?text=Hello, you have .*300.* off on your next order.*LATE50/,
    );
    expect(container.textContent).toMatch(/500/);
    noCheckbox(container);
  });

  it("offers no message without a number to send it to", () => {
    card(forJob({ is_open: false, vouchers: [], has_code_vouchers: false, gifts: [gift()] }), null);
    expect(screen.queryByRole("link", { name: /WhatsApp/ })).toBeNull();
    expect(document.body.textContent).toMatch(/Flat 300/);
  });

  it("offers no message to a customer who asked not to be contacted (DL-6428)", () => {
    const { container } = render(
      <GiftsCard gifts={[gift({ no_contact: true })]} currency="INR" whatsApp="919876543210" />,
    );
    expect(screen.queryByRole("link", { name: /WhatsApp/ })).toBeNull();
    expect(container.textContent).toMatch(/Flat 300/);
    expect(container.textContent).toMatch(/This customer asked not to be contacted/);
  });

  it("shows them on the customer's page, and nothing when there are none", () => {
    const { container, rerender } = render(
      <GiftsCard gifts={[gift({ reason: "referral" })]} currency="INR" whatsApp="919876543210" />,
    );
    expect(container.textContent).toMatch(/Welcome reward from PD-000009/);
    expect(screen.getByRole("link", { name: /WhatsApp/ })).toBeTruthy();
    rerender(<GiftsCard gifts={[]} currency="INR" whatsApp={null} />);
    expect(container.textContent).toBe("");
  });
});

describe("voucher card on the job sheet", () => {
  it("comes with the automatic voucher chosen, and applies it with the bill", async () => {
    const apply = vi.fn(async () => ({ ok: true as const, data: { discount: 50 } }));
    const { container } = render(
      <VoucherJobCard
        jobId={id(1)}
        data={forJob()}
        currency="INR"
        actions={{ apply, remove: vi.fn() }}
      />,
    );
    noCheckbox(container);
    expect((screen.getByRole("combobox") as HTMLSelectElement).value).toBe(id(3));
    fireEvent.change(screen.getByLabelText(/Bill before discount/), { target: { value: "1000" } });
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Apply voucher" })));
    expect(apply.mock.calls[0]).toEqual([
      expect.objectContaining({ jobId: id(1), voucherId: id(3), code: null, billAmount: "1000" }),
    ]);
  });

  it("sends a typed code instead of the picked voucher", async () => {
    const apply = vi.fn(async () => ({ ok: true as const, data: { discount: 100 } }));
    render(
      <VoucherJobCard
        jobId={id(1)}
        data={forJob()}
        currency="INR"
        actions={{ apply, remove: vi.fn() }}
      />,
    );
    fireEvent.change(screen.getByLabelText(/customer's code/), { target: { value: "save10" } });
    fireEvent.change(screen.getByLabelText(/Bill before discount/), { target: { value: "500" } });
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Apply voucher" })));
    expect(apply.mock.calls[0]).toEqual([
      expect.objectContaining({ voucherId: null, code: "SAVE10", billAmount: "500" }),
    ]);
  });

  it("shows the database's refusal in plain words", async () => {
    const apply = vi.fn(async () => ({
      ok: false as const,
      errors: ["voucher_budget_used_up" as const],
    }));
    render(
      <VoucherJobCard
        jobId={id(1)}
        data={forJob()}
        currency="INR"
        actions={{ apply, remove: vi.fn() }}
      />,
    );
    fireEvent.change(screen.getByLabelText(/Bill before discount/), { target: { value: "1000" } });
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Apply voucher" })));
    expect(screen.getByRole("alert").textContent).toMatch(/budget is used up/);
  });

  it("says what to give off in the billing software, and removes with a reason", async () => {
    const remove = vi.fn(async () => ({ ok: true as const, data: {} }));
    render(
      <VoucherJobCard
        jobId={id(1)}
        data={forJob({
          use: {
            id: id(9),
            voucher_id: id(2),
            name: "Flat 300",
            kind: "flat_off",
            discount: 300,
            created_at: "2026-11-23T10:00:00Z",
            by: "Demo Manager",
            is_coupon: false,
            may_remove: true,
          },
        })}
        currency="INR"
        actions={{ apply: vi.fn(), remove }}
      />,
    );
    expect(screen.getByText(/Give ₹300.00 off in your billing software/)).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Remove voucher" }));
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Remove" })));
    expect(remove).not.toHaveBeenCalled();
    fireEvent.change(screen.getByLabelText(/Reason/), { target: { value: "Wrong voucher" } });
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Remove" })));
    expect(remove.mock.calls[0]).toEqual([
      expect.objectContaining({ jobId: id(1), reason: "Wrong voucher" }),
    ]);
  });

  it("names the voucher without its amount where amounts are switched off for the reader", () => {
    render(
      <VoucherJobCard
        jobId={id(1)}
        data={forJob({
          is_open: false,
          use: {
            id: id(9),
            voucher_id: id(2),
            name: "Flat 300",
            kind: "flat_off",
            discount: null,
            created_at: "2026-11-23T10:00:00Z",
            by: "Demo Manager",
            is_coupon: false,
            may_remove: true,
          },
        })}
        currency="INR"
        actions={{ apply: vi.fn(), remove: vi.fn() }}
      />,
    );
    expect(screen.getByText(/Flat 300/)).toBeTruthy();
    expect(screen.queryByText(/off in your billing software/)).toBeNull();
    expect(screen.queryByRole("button", { name: "Remove voucher" })).toBeNull();
  });

  it("says why when points block a voucher, and hides on a closed job with none", () => {
    render(
      <VoucherJobCard
        jobId={id(1)}
        data={forJob({ points_block: true })}
        currency="INR"
        actions={{ apply: vi.fn(), remove: vi.fn() }}
      />,
    );
    expect(screen.getByText(/Points were used on this job/)).toBeTruthy();
    const { container } = render(
      <VoucherJobCard
        jobId={id(1)}
        data={forJob({ is_open: false })}
        currency="INR"
        actions={{ apply: vi.fn(), remove: vi.fn() }}
      />,
    );
    expect(container.innerHTML).toBe("");
  });
});

const row = (over: Partial<VoucherRow> = {}): VoucherRow => ({
  id: id(2),
  name: "Coupon 200",
  kind: "flat_off",
  value: 200,
  max_discount: null,
  min_invoice: 0,
  workspace_ids: [id(20)],
  branch_ids: [id(30)],
  audience: "everyone",
  named_customer_ids: [],
  how_applied: "code",
  code: null,
  is_coupon: true,
  valid_from: "2026-11-01T00:00:00Z",
  valid_to: "2026-12-31T00:00:00Z",
  weekdays: null,
  time_from: null,
  time_to: null,
  budget: 1000,
  uses_limit: null,
  per_customer_limit: 1,
  apply_role_ids: [],
  is_active: true,
  is_used: true,
  uses: 3,
  discount_given: 600,
  coupons_made: 10,
  coupons_used: 3,
  created_at: "2026-11-01T00:00:00Z",
  ...over,
});

describe("vouchers settings", () => {
  const actions = () => ({
    save: vi.fn(async () => ({ ok: true as const, data: { id: id(2) } })),
    switchOn: vi.fn(async () => ({ ok: true as const, data: {} })),
    makeCoupons: vi.fn(async () => ({ ok: true as const, data: { made: 50 } })),
    downloadCodes: vi.fn(async () => ({ ok: true as const, data: { csv: "code,used\r\n" } })),
  });
  const lists = {
    workspaces: [{ id: id(20), name: "Lab sample collection" }],
    branches: [{ id: id(30), name: "Clinic" }],
    roles: [
      { id: id(40), name: "Owner", base_key: "owner" },
      { id: id(41), name: "Branch Manager", base_key: "branch_manager" },
      { id: id(42), name: "Receptionist", base_key: "receptionist" },
    ],
  };

  it("lists what each voucher gave and makes coupon codes", async () => {
    const a = actions();
    const { container } = render(
      <VoucherScreen
        vouchers={[row()]}
        {...lists}
        named={{}}
        timeZone="Asia/Kolkata"
        currency="INR"
        now="2026-11-23T10:00:00Z"
        actions={a}
      />,
    );
    noCheckbox(container);
    expect(screen.getByText(/Given ₹600.00 in 3 uses/)).toBeTruthy();
    expect(screen.getByText(/₹400.00 of the budget left/)).toBeTruthy();
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Make codes" })));
    expect(a.makeCoupons.mock.calls[0]).toEqual([
      { voucherId: id(2), count: "50" },
      expect.any(String),
    ]);
    expect(screen.getByRole("status").textContent).toMatch(/50 codes made/);
  });

  it("makes a new voucher with Owner and Branch Manager able to apply it", async () => {
    const a = actions();
    const { container } = render(
      <VoucherScreen
        vouchers={[]}
        {...lists}
        named={{}}
        timeZone="Asia/Kolkata"
        currency="INR"
        now="2026-11-23T10:00:00Z"
        actions={a}
      />,
    );
    fireEvent.click(screen.getByRole("button", { name: "New voucher" }));
    noCheckbox(container);
    fireEvent.change(screen.getByLabelText(/^Name/), { target: { value: "Diwali" } });
    fireEvent.click(screen.getByRole("button", { name: "% off" }));
    fireEvent.change(screen.getByLabelText(/Percentage off/), { target: { value: "10" } });
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Save voucher" })));
    expect(a.save.mock.calls[0]).toEqual([
      expect.objectContaining({
        name: "Diwali",
        kind: "percent_off",
        value: "10",
        workspaceIds: [id(20)],
        branchIds: [id(30)],
        applyRoleIds: [id(40), id(41)],
        perCustomerLimit: "1",
        howApplied: "staff_picks",
      }),
      expect.any(String),
    ]);
  });

  describe("telling the staff about a flash sale (DL-6417)", () => {
    const start = (tell: Parameters<typeof VoucherScreen>[0]["tellStaff"], a = actions()) => {
      render(
        <>
          <Toaster />
          <VoucherScreen
            vouchers={[]}
            {...lists}
            named={{}}
            timeZone="Asia/Kolkata"
            currency="INR"
            now="2026-11-23T10:00:00Z"
            actions={a}
            tellStaff={tell}
          />
        </>,
      );
      fireEvent.click(screen.getByRole("button", { name: "New voucher" }));
      fireEvent.change(screen.getByLabelText(/^Name/), { target: { value: "Friday evening" } });
      fireEvent.change(screen.getByLabelText(/^Amount off/), { target: { value: "50" } });
      fireEvent.change(screen.getByLabelText(/^Ends/), { target: { value: "2027-01-31T20:00" } });
      return a;
    };
    const everyone = { allBranches: true, branches: [{ id: id(30), name: "Main" }], roles: [] };
    const flash = () => {
      fireEvent.click(screen.getByRole("switch", { name: "Flash sale" }));
      for (const d of ["Mon", "Tue", "Wed", "Thu", "Sat", "Sun"])
        fireEvent.click(screen.getByRole("switch", { name: d }));
    };

    it("offers it for a flash sale only, and sends the words the person sees after the save", async () => {
      const send = vi.fn(async () => ({ ok: true as const, data: { notified: 4 } }));
      const a = start({ audience: everyone, send });
      expect(screen.queryByRole("switch", { name: /Tell the staff/ })).toBeNull();
      flash();
      fireEvent.click(screen.getByRole("switch", { name: /Tell the staff/ }));
      const words = screen.getByLabelText(/^What the staff read/) as HTMLTextAreaElement;
      expect(words.value).toBe(
        "₹50.00 off. Fri, 5:00 PM to 7:00 PM. The sale ends on 31 Jan 2027, 8:00 PM.",
      );
      await act(async () => fireEvent.click(screen.getByRole("button", { name: "Save voucher" })));
      expect(a.save).toHaveBeenCalledTimes(1);
      expect(send.mock.calls[0]).toEqual([
        {
          title: "Friday evening",
          message: words.value,
          // Every location of the company: everybody.
          branchIds: [],
          roleIds: [],
          mustAcknowledge: false,
          showFrom: "",
          showUntil: "2027-01-31T20:00",
        },
        expect.any(String),
      ]);
    });

    it("sends nothing when the voucher is refused, or when it was not asked for", async () => {
      const send = vi.fn(async () => ({ ok: true as const, data: { notified: 4 } }));
      const a = start({ audience: everyone, send });
      flash();
      const press = () =>
        act(async () => fireEvent.click(screen.getByRole("button", { name: "Save voucher" })));
      fireEvent.click(screen.getByRole("switch", { name: /Tell the staff/ }));
      a.save.mockResolvedValueOnce({ ok: false, errors: ["name_required"] } as never);
      await press();
      expect(a.save).toHaveBeenCalledTimes(1);
      expect(send).not.toHaveBeenCalled();
      fireEvent.click(screen.getByRole("switch", { name: /Tell the staff/ }));
      await press();
      expect(a.save).toHaveBeenCalledTimes(2);
      expect(send).not.toHaveBeenCalled();
    });

    it("shows a sale of more than a year for a week, as the longest announcement is a year", async () => {
      const send = vi.fn(async () => ({ ok: true as const, data: { notified: 4 } }));
      start({ audience: everyone, send });
      flash();
      fireEvent.change(screen.getByLabelText(/^Ends/), { target: { value: "2036-01-31T20:00" } });
      fireEvent.click(screen.getByRole("switch", { name: /Tell the staff/ }));
      await act(async () => fireEvent.click(screen.getByRole("button", { name: "Save voucher" })));
      expect(send.mock.calls[0]).toEqual([
        expect.objectContaining({ showUntil: "" }),
        expect.any(String),
      ]);
    });

    it("says that the voucher is saved when only the announcement failed", async () => {
      toast.clear();
      const send = vi.fn(async () => ({ ok: false as const, errors: ["failed" as const] }));
      start({ audience: { ...everyone, allBranches: false }, send });
      flash();
      fireEvent.click(screen.getByRole("switch", { name: /Tell the staff/ }));
      await act(async () => fireEvent.click(screen.getByRole("button", { name: "Save voucher" })));
      // A person of some locations tells the staff of those.
      expect(send.mock.calls[0]).toEqual([
        expect.objectContaining({ branchIds: [id(30)] }),
        expect.any(String),
      ]);
      expect(document.querySelector(".hd-toast")?.textContent).toMatch(
        /voucher is saved, but the staff were not told/,
      );
      expect(screen.getByRole("button", { name: "New voucher" })).toBeTruthy();
    });

    it("is not offered to somebody who may not send announcements", () => {
      start(null);
      flash();
      expect(screen.queryByRole("switch", { name: /Tell the staff/ })).toBeNull();
    });
  });

  it("keeps a coupon a coupon when changing it", () => {
    render(
      <VoucherScreen
        vouchers={[row()]}
        {...lists}
        named={{}}
        timeZone="Asia/Kolkata"
        currency="INR"
        now="2026-11-23T10:00:00Z"
        actions={actions()}
      />,
    );
    fireEvent.click(screen.getByRole("button", { name: "Change" }));
    expect(screen.queryByRole("button", { name: "Staff pick it" })).toBeNull();
    expect(screen.getByRole("button", { name: "Coupons" }).getAttribute("aria-pressed")).toBe(
      "true",
    );
  });
});

describe("VIP on Customer 360", () => {
  it("shows VIP since and switches it for people who may", async () => {
    const setVip = vi.fn(async () => ({ ok: true as const, data: { is_vip: false } }));
    render(<VipCard customerId={id(1)} isVip vipSince="2026-11-20T10:00:00Z" setVip={setVip} />);
    expect(screen.getByText(/VIP since/)).toBeTruthy();
    await act(async () => fireEvent.click(screen.getByRole("switch")));
    expect(setVip.mock.calls[0]).toEqual([{ customerId: id(1), isVip: false }, expect.any(String)]);
  });
});
