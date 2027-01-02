import { beforeEach, describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen } from "@testing-library/react";
import { MembershipsCard, type MembershipActions } from "./ui/MembershipsCard";
import type { CustomerMemberships, SoldMembership } from "./model";

const refresh = vi.fn();
vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh }) }));
beforeEach(() => refresh.mockClear());

// Selling, extending and sharing on the customer's page: the payment lines add up to the price, an
// end date only moves forward with a reason, and each step is offered only to who may take it.

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const sold = (over: Partial<SoldMembership> = {}): SoldMembership => ({
  id: id(10),
  name: "Five washes",
  starts_on: "2026-11-01",
  ends_on: "2027-10-31",
  is_live: true,
  is_expired: false,
  visits: 5,
  visits_left: 3,
  prepaid_amount: null,
  prepaid_left: null,
  price: 2500,
  cancelled_at: null,
  cancel_reason: null,
  is_unused: false,
  workspaces: ["Laundry"],
  ...over,
});
const gold = {
  id: id(2),
  name: "Gold",
  kind: "both" as const,
  visits: 5,
  prepaid_amount: 2000,
  price: 2500,
  valid_days: 365,
};
const customer = (over: Partial<CustomerMemberships> = {}): CustomerMemberships => ({
  prepaid_balance: 0,
  memberships: [],
  may_sell: true,
  may_extend: true,
  may_cancel: false,
  may_share: true,
  packages: [gold, { ...gold, id: id(4), name: "Welcome", price: 0 }],
  modes: [
    { id: id(5), name: "Cash" },
    { id: id(6), name: "UPI" },
  ],
  branches: [
    { id: id(3), name: "Main" },
    { id: id(7), name: "North" },
  ],
  ...over,
});
const yes = <T,>(data: T) =>
  vi.fn<(sent: unknown) => Promise<{ ok: true; data: T }>>(async () => ({ ok: true, data }));
const no = (key: string) => vi.fn(async () => ({ ok: false as const, errors: [key] })) as never;
const show = (data: CustomerMemberships, over: Partial<MembershipActions> = {}) =>
  render(
    <MembershipsCard
      customerId={id(1)}
      data={data}
      currency="INR"
      actions={{ sell: null, extend: null, cancelSale: null, share: null, ...over }}
    />,
  );
const press = (name: string | RegExp) =>
  act(async () => {
    fireEvent.click(screen.getByRole("button", { name }));
  });
const type = (label: string | RegExp, value: string, i = 0) =>
  fireEvent.change(screen.getAllByLabelText(label)[i]!, { target: { value } });
const said = () => screen.getByRole("alert").textContent;

describe("selling a package", () => {
  it("in two payments: sold only when they add up to the price, at the chosen location", async () => {
    const sell = yes({ id: id(9), ends_on: "2027-10-31" });
    show(customer(), { sell });
    await press("Sell membership");
    type("Package", id(2));
    await press("Split the payment");
    type("Amount", "1000", 0);
    type("Paid by", id(6), 1);
    type("Amount", "1499.99", 1);
    await press("Sell");
    expect(said()).toMatch(/Choose your branch.*add up to the package price/i);
    expect(sell).not.toHaveBeenCalled();
    type("Amount", "1500", 1);
    type("Branch", id(7));
    await press("Sell");
    expect(sell).toHaveBeenCalledWith(
      expect.objectContaining({
        customerId: id(1),
        packageId: id(2),
        branchId: id(7),
        price: 2500,
        lines: [
          { modeId: id(5), amount: "1000" },
          { modeId: id(6), amount: "1500" },
        ],
      }),
    );
    expect(refresh).toHaveBeenCalledOnce();
  });

  it("is sold once, however often Sell is pressed while the answer is on its way", async () => {
    let answer: (r: unknown) => void = () => {};
    const sell = vi.fn(() => new Promise((r) => (answer = r)));
    show(customer({ branches: [{ id: id(3), name: "Main" }] }), { sell: sell as never });
    expect(screen.queryByLabelText("Package")).toBeNull();
    await press("Sell membership");
    type("Package", id(2));
    await press("Sell");
    const button = document.querySelector<HTMLButtonElement>('.mbr-form button[type="submit"]')!;
    expect(button.disabled).toBe(true);
    await act(async () => fireEvent.click(button));
    expect(sell).toHaveBeenCalledOnce();
    await act(async () => answer({ ok: true, data: { id: id(9), ends_on: "2027-10-31" } }));
    expect(refresh).toHaveBeenCalledOnce();
  });

  it("splits into four payments at most, and takes the last one away again", async () => {
    show(customer(), { sell: yes({ id: id(9), ends_on: "" }) });
    await press("Sell membership");
    type("Package", id(2));
    for (let i = 0; i < 3; i++) await press("Split the payment");
    expect(screen.getAllByLabelText("Amount")).toHaveLength(4);
    expect(screen.queryByRole("button", { name: "Split the payment" })).toBeNull();
    await press("Remove last line");
    expect(screen.getAllByLabelText("Amount")).toHaveLength(3);
  });

  it("takes no payment for a free package", async () => {
    const sell = yes({ id: id(9), ends_on: "" });
    show(customer({ branches: [{ id: id(3), name: "Main" }] }), { sell });
    await press("Sell membership");
    type("Package", id(4));
    expect(screen.queryByLabelText("Amount")).toBeNull();
    await press("Sell");
    expect(sell).toHaveBeenCalledWith(
      expect.objectContaining({ branchId: id(3), lines: [], price: 0 }),
    );
  });

  it("stays open with the reason when it is refused, and closes on Cancel", async () => {
    show(customer({ branches: [{ id: id(3), name: "Main" }] }), {
      sell: no("membership_package_off"),
    });
    await press("Sell membership");
    type("Package", id(2));
    await press("Sell");
    expect(said()).toBe("This package is switched off.");
    expect(refresh).not.toHaveBeenCalled();
    await press("Cancel");
    expect(screen.queryByLabelText("Package")).toBeNull();
  });

  it("is offered only to who may sell", () => {
    show(customer({ may_sell: false }), { sell: yes({ id: id(9), ends_on: "" }) });
    expect(screen.queryByRole("button", { name: "Sell membership" })).toBeNull();
  });
});

describe("extending a package", () => {
  const data = customer({ memberships: [sold()] });

  it("only to a later day, with a reason", async () => {
    const extend = yes({ ends_on: "2027-12-31" });
    show(data, { extend });
    await press("Extend");
    type("New end date", "2027-10-31");
    await press("Extend");
    expect(said()).toMatch(/later end date.*Give the reason/);
    expect(extend).not.toHaveBeenCalled();
    type("New end date", "2027-12-31");
    type("Reason", "Shop was closed");
    await press("Extend");
    expect(extend).toHaveBeenCalledWith(
      expect.objectContaining({
        membershipId: id(10),
        newEndsOn: "2027-12-31",
        reason: "Shop was closed",
      }),
    );
    expect(refresh).toHaveBeenCalledOnce();
    expect(screen.queryByLabelText("New end date")).toBeNull();
  });

  it("says why when it is refused", async () => {
    show(data, { extend: no("membership_expired") });
    await press("Extend");
    type("New end date", "2027-12-31");
    type("Reason", "Shop was closed");
    await press("Extend");
    expect(said()).toBe("This package has ended.");
    await press("Cancel");
    expect(screen.queryByLabelText("New end date")).toBeNull();
  });

  it("is not offered on a package that has ended", () => {
    show(customer({ memberships: [sold({ is_live: false })] }), {
      extend: yes({ ends_on: "" }),
    });
    expect(screen.queryByRole("button", { name: "Extend" })).toBeNull();
  });
});

describe("sharing the wallet", () => {
  it("makes the link on a press, for the person to send or copy", async () => {
    const writeText = vi.fn(async () => {});
    vi.stubGlobal("navigator", { ...navigator, clipboard: { writeText } });
    const url = "https://example.test/w/abc";
    const share = yes({ url, whatsApp: "https://wa.me/919876543210" });
    show(customer(), { share });
    expect(share).not.toHaveBeenCalled();
    await press("Share wallet");
    expect(screen.getByText(url)).toBeTruthy();
    expect(screen.getByRole("link", { name: "Send on WhatsApp" }).getAttribute("href")).toBe(
      `https://wa.me/919876543210?text=${encodeURIComponent(`Here is your wallet: ${url}`)}`,
    );
    await press("Copy link");
    expect(writeText).toHaveBeenCalledWith(url);
    vi.unstubAllGlobals();
  });

  it("offers no WhatsApp without a number, and shows no link when refused", async () => {
    const { unmount } = show(customer(), {
      share: yes({ url: "https://x.test/w", whatsApp: null }),
    });
    await press("Share wallet");
    expect(screen.queryByRole("link")).toBeNull();
    unmount();
    show(customer(), { share: no("customer_not_active") });
    await press("Share wallet");
    expect(said()).toBe("This customer record is not active.");
    expect(screen.getByRole("button", { name: "Share wallet" })).toBeTruthy();
  });
});
