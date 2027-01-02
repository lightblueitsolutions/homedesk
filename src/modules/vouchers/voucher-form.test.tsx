import { beforeEach, describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen } from "@testing-library/react";
import type { VoucherRow } from "./model";

const refresh = vi.fn();
vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh }) }));

const { VoucherScreen } = await import("./ui/VoucherScreen");
const { VipAmountForm } = await import("./ui/Vip");

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;

const row = (over: Partial<VoucherRow> = {}): VoucherRow => ({
  id: id(2),
  name: "Festival 10%",
  kind: "percent_off",
  value: 10,
  max_discount: 50,
  min_invoice: 500,
  workspace_ids: [id(20)],
  branch_ids: [id(30)],
  audience: "named",
  named_customer_ids: [id(50), id(51)],
  how_applied: "code",
  code: "FEST10",
  is_coupon: false,
  valid_from: "2026-11-01T00:00:00Z",
  valid_to: "2026-12-31T12:30:00Z",
  weekdays: [5, 6],
  time_from: "17:00:00",
  time_to: "19:00:00",
  budget: 1000,
  uses_limit: 20,
  per_customer_limit: null,
  apply_role_ids: [id(41)],
  is_active: true,
  is_used: false,
  uses: 3,
  discount_given: 150,
  coupons_made: 0,
  coupons_used: 0,
  created_at: "2026-11-01T00:00:00Z",
  ...over,
});

const actions = () => ({
  save: vi.fn<(input: unknown, key: string) => Promise<unknown>>(async () => ({
    ok: true,
    data: { id: id(2) },
  })),
  switchOn: vi.fn(async () => ({ ok: true as const, data: {} })),
  makeCoupons: vi.fn(async () => ({ ok: true as const, data: { made: 25 } })),
  downloadCodes: vi.fn(async () => ({
    ok: true as const,
    data: { csv: "code,used\r\nA1,no\r\n" },
  })),
});

const show = (vouchers: VoucherRow[], a = actions()) => {
  render(
    <VoucherScreen
      vouchers={vouchers}
      workspaces={[
        { id: id(20), name: "Lab" },
        { id: id(21), name: "Pharmacy" },
      ]}
      branches={[
        { id: id(30), name: "Clinic" },
        { id: id(31), name: "North" },
      ]}
      roles={[
        { id: id(40), name: "Owner", base_key: "owner" },
        { id: id(41), name: "Branch Manager", base_key: "branch_manager" },
        { id: id(42), name: "Receptionist", base_key: "receptionist" },
      ]}
      // The second named customer is one this person may not see: it has no number here.
      named={{ [id(50)]: "+919876543210" }}
      timeZone="Asia/Kolkata"
      currency="INR"
      now="2026-11-23T10:00:00Z"
      actions={a as never}
    />,
  );
  return a;
};

const type = (label: RegExp, value: string) =>
  fireEvent.change(screen.getByLabelText(label), { target: { value } });
const press = (name: string) => fireEvent.click(screen.getByRole("button", { name }));
const flip = (name: string | RegExp) => fireEvent.click(screen.getByRole("switch", { name }));
const save = () => act(async () => press("Save voucher"));
const sent = (a: ReturnType<typeof actions>) =>
  a.save.mock.calls.at(-1)![0] as Record<string, unknown>;

beforeEach(() => refresh.mockClear());

describe("changing a voucher", () => {
  it("sends back every rule that was not touched, exactly as it stood", async () => {
    const a = show([row()]);
    press("Change");
    await save();
    expect(sent(a)).toEqual({
      id: id(2),
      name: "Festival 10%",
      kind: "percent_off",
      value: "10",
      maxDiscount: "50",
      minInvoice: "500",
      workspaceIds: [id(20)],
      branchIds: [id(30)],
      audience: "named",
      namedMobiles: "+919876543210",
      howApplied: "code",
      code: "FEST10",
      // The company's own clock, five and a half hours ahead of the stored time.
      validFrom: "2026-11-01T05:30",
      validTo: "2026-12-31T18:00",
      isFlash: true,
      weekdays: [5, 6],
      timeFrom: "17:00",
      timeTo: "19:00",
      budget: "1000",
      usesLimit: "20",
      // No limit stays no limit: it does not fall back to a new voucher's one use.
      perCustomerLimit: "",
      applyRoleIds: [id(41)],
      isActive: true,
    });
    expect(screen.getByRole("button", { name: "New voucher" })).toBeTruthy();
    expect(refresh).toHaveBeenCalledTimes(1);
  });

  it("sends each limit, place, day and role as it was changed", async () => {
    const a = show([row()]);
    press("Change");
    type(/^Most it can take off/, "75");
    type(/^Minimum bill/, "800");
    type(/^The code/, "winter-10");
    type(/^Their mobile numbers/, "9876543210\n+97150123456");
    type(/^Starts/, "2026-12-01T09:00");
    type(/^From/, "10:00");
    type(/^To$/, "12:00");
    type(/^Total budget/, "2000");
    type(/^Total uses/, "40");
    type(/^Uses per customer/, "2");
    flip("Pharmacy");
    flip("Lab");
    flip("North");
    flip("Mon");
    flip("Sat");
    flip("Branch Manager");
    flip("Receptionist");
    flip("Voucher is on");
    await save();
    expect(sent(a)).toMatchObject({
      maxDiscount: "75",
      minInvoice: "800",
      // A code is written in capitals, so it reads the same on every phone.
      code: "WINTER-10",
      namedMobiles: "9876543210\n+97150123456",
      validFrom: "2026-12-01T09:00",
      timeFrom: "10:00",
      timeTo: "12:00",
      budget: "2000",
      usesLimit: "40",
      perCustomerLimit: "2",
      workspaceIds: [id(21)],
      branchIds: [id(30), id(31)],
      weekdays: [1, 5],
      applyRoleIds: [id(42)],
      isActive: false,
    });
  });

  it("does not offer coupons for a voucher that is none, nor a role switch for the Owner", () => {
    show([row()]);
    press("Change");
    expect(screen.queryByRole("button", { name: "Coupons" })).toBeNull();
    expect(screen.queryByRole("switch", { name: "Owner" })).toBeNull();
    expect(screen.getByText("The Owner always can.")).toBeTruthy();
  });

  it("keeps the kind of discount of a voucher that was used", async () => {
    const a = show([row({ is_used: true })]);
    press("Change");
    press("Free delivery");
    await save();
    expect(sent(a).kind).toBe("percent_off");
  });

  it("lets a voucher nobody used change its kind", async () => {
    const a = show([row()]);
    press("Change");
    press("Free delivery");
    await save();
    expect(sent(a).kind).toBe("free_delivery");
  });

  it("keeps everything that was typed when the voucher is refused, and Cancel saves nothing", async () => {
    const a = show([row()]);
    a.save.mockResolvedValueOnce({ ok: false, errors: ["voucher_code_taken"] });
    press("Change");
    type(/^The code/, "save10");
    await save();
    expect(screen.getByRole("alert").textContent).toMatch(/already uses this code/);
    expect((screen.getByLabelText(/^The code/) as HTMLInputElement).value).toBe("SAVE10");
    press("Cancel");
    expect(a.save).toHaveBeenCalledTimes(1);
    expect(screen.getByRole("button", { name: "Change" })).toBeTruthy();
  });
});

describe("the list of vouchers", () => {
  it("switches one off, and says so in plain words when that is refused", async () => {
    const a = show([row()]);
    a.switchOn.mockResolvedValueOnce({ ok: false, errors: ["not_allowed"] } as never);
    await act(async () => flip("On: Festival 10%"));
    expect(a.switchOn.mock.calls[0]).toEqual([{ id: id(2), isActive: false }, expect.any(String)]);
    expect(screen.getByRole("alert").textContent).toMatch(/do not have permission/);
    expect(refresh).not.toHaveBeenCalled();
    await act(async () => flip("On: Festival 10%"));
    expect(screen.queryByRole("alert")).toBeNull();
    expect(refresh).toHaveBeenCalledTimes(1);
  });

  it("never shows a budget below zero", () => {
    show([row({ discount_given: 1200 })]);
    expect(screen.getByText(/₹0.00 of the budget left/)).toBeTruthy();
  });
});

describe("coupon codes", () => {
  const coupon = row({ is_coupon: true, code: null, coupons_made: 10, name: "New year / 200" });

  it("makes the number that was typed, and says why when that is refused", async () => {
    const a = show([coupon]);
    type(/^How many codes/, "25");
    await act(async () => press("Make codes"));
    expect(a.makeCoupons.mock.calls[0]).toEqual([
      { voucherId: id(2), count: "25" },
      expect.any(String),
    ]);
    expect(screen.getByRole("status").textContent).toBe("25 codes made.");
    a.makeCoupons.mockResolvedValueOnce({ ok: false, errors: ["coupon_count_invalid"] } as never);
    type(/^How many codes/, "5000");
    await act(async () => press("Make codes"));
    expect(screen.getByRole("alert").textContent).toMatch(/1 to 1,000 codes at a time/);
  });

  it("puts the codes in a file named after the voucher, and nothing when refused", async () => {
    const a = show([coupon]);
    const files: Blob[] = [];
    const names: string[] = [];
    const make = vi.fn((b: Blob) => {
      files.push(b);
      return "blob:codes";
    });
    const drop = vi.fn();
    vi.stubGlobal("URL", Object.assign(URL, { createObjectURL: make, revokeObjectURL: drop }));
    const click = vi.spyOn(HTMLAnchorElement.prototype, "click").mockImplementation(function (
      this: HTMLAnchorElement,
    ) {
      names.push(this.download);
    });
    a.downloadCodes.mockResolvedValueOnce({ ok: false, errors: ["not_allowed"] } as never);
    await act(async () => press("Download codes"));
    expect(names).toEqual([]);
    expect(screen.getByRole("alert").textContent).toMatch(/do not have permission/);
    await act(async () => press("Download codes"));
    expect(names).toEqual(["New-year-200-codes.csv"]);
    expect(files[0]!.type).toBe("text/csv");
    expect(files[0]!.size).toBe("code,used\r\nA1,no\r\n".length);
    // The codes do not stay behind in the browser's memory.
    expect(drop).toHaveBeenCalledWith("blob:codes");
    click.mockRestore();
    vi.unstubAllGlobals();
  });

  it("offers no download before any code was made", () => {
    show([row({ is_coupon: true, coupons_made: 0 })]);
    expect(screen.queryByRole("button", { name: "Download codes" })).toBeNull();
  });
});

describe("the automatic VIP amount", () => {
  it("saves the amount, keeps an empty one empty, and shows a refusal", async () => {
    const send = vi.fn<(input: unknown, key: string) => Promise<unknown>>(async () => ({
      ok: true,
      data: {},
    }));
    const { unmount } = render(<VipAmountForm initial={25000} save={send as never} />);
    const field = screen.getByLabelText(/^Make VIP when/) as HTMLInputElement;
    expect(field.value).toBe("25000");
    send.mockResolvedValueOnce({ ok: false, errors: ["amount_invalid"] });
    fireEvent.change(field, { target: { value: "lots" } });
    await act(async () => press("Save"));
    expect(screen.getByRole("alert").textContent).toMatch(/Type an amount/);
    expect(refresh).not.toHaveBeenCalled();
    fireEvent.change(field, { target: { value: "30000" } });
    await act(async () => press("Save"));
    expect(send.mock.calls.map((c) => c[0])).toEqual([
      { autoVipSalesAmount: "lots" },
      { autoVipSalesAmount: "30000" },
    ]);
    expect(screen.queryByRole("alert")).toBeNull();
    expect(refresh).toHaveBeenCalledTimes(1);
    unmount();
    // Off is an empty field, never a zero: at zero every customer would become VIP.
    render(<VipAmountForm initial={null} save={send as never} />);
    expect((screen.getByLabelText(/^Make VIP when/) as HTMLInputElement).value).toBe("");
  });
});
