import { describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen } from "@testing-library/react";
import { PackagesScreen } from "./ui/PackagesScreen";
import { MembershipsCard } from "./ui/MembershipsCard";
import { VisitJobCard } from "./ui/VisitJobCard";
import { WalletView } from "./ui/WalletView";
import type { CustomerMemberships, MembershipsForJob, SoldMembership } from "./model";
import { bindFormats, FALLBACK_REGIONAL } from "@/core/regional/bound";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));
vi.mock("next/image", () => ({ default: () => null }));

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const banned = ["check", "box"].join("");
const noCheckbox = (c: HTMLElement) =>
  expect(c.querySelector(`input[type="${banned}"], [role="${banned}"]`)).toBeNull();

const sold = (over: Partial<SoldMembership> = {}): SoldMembership => ({
  id: id(10),
  name: "Five washes",
  starts_on: "2026-11-01",
  ends_on: "2027-10-31",
  is_live: true,
  is_expired: false,
  visits: 5,
  visits_left: 3,
  prepaid_amount: 2000,
  prepaid_left: 1500,
  price: 2500,
  cancelled_at: null,
  cancel_reason: null,
  is_unused: false,
  workspaces: ["Laundry"],
  ...over,
});
const customer = (over: Partial<CustomerMemberships> = {}): CustomerMemberships => ({
  prepaid_balance: 1500,
  memberships: [sold()],
  may_sell: true,
  may_extend: true,
  may_cancel: true,
  may_share: true,
  packages: [
    {
      id: id(2),
      name: "Gold",
      kind: "both",
      visits: 5,
      prepaid_amount: 2000,
      price: 2500,
      valid_days: 365,
    },
  ],
  modes: [
    { id: id(5), name: "Cash" },
    { id: id(6), name: "UPI" },
  ],
  branches: [{ id: id(3), name: "Main" }],
  ...over,
});

describe("membership packages settings", () => {
  it("adds a package with toggles for workspaces, never tick-boxes", async () => {
    const save = vi.fn(async () => ({ ok: true as const, data: { id: id(9) } }));
    const { container } = render(
      <PackagesScreen
        data={{ may_manage: true, packages: [], workspaces: [{ id: id(1), name: "Laundry" }] }}
        currency="INR"
        save={save}
      />,
    );
    fireEvent.click(screen.getByRole("button", { name: "Add package" }));
    noCheckbox(container);
    fireEvent.change(screen.getByLabelText("Name"), { target: { value: "Five washes" } });
    fireEvent.change(screen.getByLabelText("Number of visits"), { target: { value: "5" } });
    fireEvent.click(screen.getByRole("switch", { name: /Laundry/ }));
    fireEvent.change(screen.getByLabelText("Price"), { target: { value: "999" } });
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Save" })));
    expect(save).toHaveBeenCalledWith(
      expect.objectContaining({
        name: "Five washes",
        visits: "5",
        workspaceIds: [id(1)],
        price: "999",
      }),
      expect.any(String),
    );
  });
});

describe("Customer 360 memberships", () => {
  it("shows the balance, visits left and end date", () => {
    render(
      <MembershipsCard
        customerId={id(1)}
        data={customer()}
        currency="INR"
        actions={{ sell: null, extend: null, cancelSale: null, share: null }}
      />,
    );
    expect(screen.getByText("3 of 5")).toBeTruthy();
    expect(screen.getByText("Visits for: Laundry")).toBeTruthy();
    expect(screen.queryByRole("button", { name: "Sell membership" })).toBeNull();
  });
  it("sells with the price filled in, refusing lines that do not add up", async () => {
    const sell = vi.fn(async () => ({
      ok: true as const,
      data: { id: id(7), ends_on: "2027-11-23" },
    }));
    render(
      <MembershipsCard
        customerId={id(1)}
        data={customer()}
        currency="INR"
        actions={{ sell, extend: null, cancelSale: null, share: null }}
      />,
    );
    fireEvent.click(screen.getByRole("button", { name: "Sell membership" }));
    fireEvent.change(screen.getByLabelText("Package"), { target: { value: id(2) } });
    expect((screen.getByLabelText("Amount") as HTMLInputElement).value).toBe("2500");
    fireEvent.change(screen.getByLabelText("Amount"), { target: { value: "2000" } });
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Sell" })));
    expect(sell).not.toHaveBeenCalled();
    expect(screen.getByRole("alert").textContent).toMatch(/add up to the package price/);
    fireEvent.change(screen.getByLabelText("Amount"), { target: { value: "2500" } });
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Sell" })));
    expect(sell).toHaveBeenCalledWith(
      expect.objectContaining({
        packageId: id(2),
        branchId: id(3),
        lines: [{ modeId: id(5), amount: "2500" }],
      }),
    );
  });
  it("cancels an unused sale with a reason, and says what is given back", async () => {
    const cancelSale = vi.fn(async () => ({ ok: true as const, data: { given_back: 2500 } }));
    const card = (m: SoldMembership, action: typeof cancelSale | null) => (
      <MembershipsCard
        customerId={id(1)}
        data={customer({ memberships: [m] })}
        currency="INR"
        actions={{ sell: null, extend: null, cancelSale: action, share: null }}
      />
    );
    const { rerender } = render(card(sold(), cancelSale));
    // Partly used: the step is not offered.
    expect(screen.queryByRole("button", { name: "Cancel this sale" })).toBeNull();
    rerender(card(sold({ is_unused: true }), null));
    expect(screen.queryByRole("button", { name: "Cancel this sale" })).toBeNull();
    rerender(
      card(
        sold({ is_unused: true, branch: "Main", paid: [{ mode: "Cash", amount: 2500 }] }),
        cancelSale,
      ),
    );
    fireEvent.click(screen.getByRole("button", { name: "Cancel this sale" }));
    expect(screen.getByText(/2,500.* is recorded as given back today/)).toBeTruthy();
    expect(screen.getByText(/^Paid at Main: Cash .*2,500/)).toBeTruthy();
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Cancel the sale" })));
    expect(cancelSale).not.toHaveBeenCalled();
    expect(screen.getByRole("alert").textContent).toMatch(/Give the reason/);
    fireEvent.change(screen.getByLabelText("Reason"), { target: { value: "Wrong person" } });
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Cancel the sale" })));
    expect(cancelSale).toHaveBeenCalledWith(
      expect.objectContaining({ membershipId: id(10), reason: "Wrong person" }),
    );
  });
  it("shows a cancelled sale with its reason and offers nothing more on it", () => {
    render(
      <MembershipsCard
        customerId={id(1)}
        data={customer({
          memberships: [
            sold({
              is_live: false,
              is_unused: false,
              cancelled_at: "2026-12-27T06:00:00Z",
              cancel_reason: "Wrong person",
            }),
          ],
        })}
        currency="INR"
        actions={{ sell: null, extend: vi.fn(), cancelSale: vi.fn(), share: null }}
      />,
    );
    expect(screen.getByText("Sale cancelled")).toBeTruthy();
    expect(screen.getByText(/^Cancelled .*: Wrong person$/)).toBeTruthy();
    expect(screen.queryByRole("button")).toBeNull();
  });
  it("makes a wallet link the person sends themselves", async () => {
    const share = vi.fn(async () => ({
      ok: true as const,
      data: { url: "https://app.example/w/abc", whatsApp: "https://wa.me/919876543210" },
    }));
    render(
      <MembershipsCard
        customerId={id(1)}
        data={customer()}
        currency="INR"
        actions={{ sell: null, extend: null, cancelSale: null, share }}
      />,
    );
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Share wallet" })));
    expect(screen.getByText("https://app.example/w/abc")).toBeTruthy();
    expect(screen.getByRole("link", { name: "Send on WhatsApp" }).getAttribute("href")).toMatch(
      /^https:\/\/wa\.me\/919876543210\?text=/,
    );
  });
});

describe("membership visit on the job sheet", () => {
  const job = (over: Partial<MembershipsForJob> = {}): MembershipsForJob => ({
    is_completed: true,
    may_change: true,
    on_job: null,
    covering: [sold()],
    ...over,
  });
  it("waits for Completed", () => {
    render(<VisitJobCard jobId={id(1)} data={job({ is_completed: false })} visit={vi.fn()} />);
    expect(screen.getByText(/once the job is completed/)).toBeTruthy();
    expect(screen.queryByRole("button", { name: "Use a visit" })).toBeNull();
  });
  it("uses a visit, and gives it back with a reason", async () => {
    const visit = vi.fn(async () => ({ ok: true as const, data: {} }));
    const { rerender } = render(<VisitJobCard jobId={id(1)} data={job()} visit={visit} />);
    await act(async () => fireEvent.click(screen.getByRole("button", { name: "Use a visit" })));
    expect(visit).toHaveBeenCalledWith(expect.objectContaining({ jobId: id(1) }));
    rerender(<VisitJobCard jobId={id(1)} data={job({ on_job: sold() })} visit={visit} />);
    fireEvent.click(screen.getByRole("button", { name: "Give the visit back" }));
    await act(async () =>
      fireEvent.click(screen.getAllByRole("button", { name: "Give the visit back" })[0]!),
    );
    expect(screen.getByRole("alert").textContent).toMatch(/Give the reason/);
  });
});

describe("shared wallet page", () => {
  // A company that writes 31.10.2027 and €1.500,00.
  const formats = bindFormats({
    ...FALLBACK_REGIONAL,
    timeZone: "Europe/Berlin",
    currencyCode: "EUR",
    dateFormat: "DD.MM.YYYY",
    numberFormat: "dot_comma",
    timeFormat: "24h",
  });
  it("shows only what the customer holds", () => {
    render(
      <WalletView
        page={{
          state: "ok",
          company: "Demo Healthcare",
          currency: "EUR",
          name: "Asha",
          expires_at: "2026-11-30T10:00:00Z",
          points: { available: 120, batches: [{ points: 120, expires_on: "2027-03-01" }] },
          prepaid_balance: 1500,
          pay_later: null,
          memberships: [
            {
              name: "Gold",
              ends_on: "2027-10-31",
              visits_left: 3,
              prepaid_left: 1500,
              workspaces: [],
            },
          ],
          free_delivery: [
            { workspaces: ["Pharmacy delivery"], ends_at: "2026-12-05T13:00:00Z" },
            { workspaces: ["Lab visits", "Light service"], ends_at: null },
          ],
        }}
        formats={formats}
      />,
    );
    expect(screen.getByRole("heading", { name: "Hello Asha" })).toBeTruthy();
    expect(screen.getByText("Demo Healthcare")).toBeTruthy();
    expect(screen.queryByText(/Pay Later/)).toBeNull();
    expect(screen.getByText("€1.500,00")).toBeTruthy();
    expect(screen.getByText(/01\.03\.2027/)).toBeTruthy();
    expect(screen.getByText(/31\.10\.2027/)).toBeTruthy();
    // Free delivery as on the customer's page: for which work, and until when or with no end (DL-6416).
    expect(screen.getByText(/^Pharmacy delivery: until 05\.12\.2026, /)).toBeTruthy();
    expect(screen.getByText("Lab visits, Light service: no end date")).toBeTruthy();
  });
  it("says when a link has expired", () => {
    render(<WalletView page={{ state: "expired" }} formats={formats} />);
    expect(screen.getByRole("status").textContent).toMatch(/expired/);
  });
});
