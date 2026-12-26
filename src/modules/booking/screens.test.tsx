import { describe, expect, it, vi, afterEach } from "vitest";
import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));
vi.mock("./server/actions", () => ({
  saveCompanySwitches: vi.fn(async () => ({ ok: true, data: {} })),
  saveBranchLink: vi.fn(async () => ({
    ok: true,
    data: { link_code: null, code_made_at: "2026-12-11T05:00:00Z" },
  })),
  newLinkCode: vi.fn(async () => ({
    ok: true,
    data: { link_code: "d".repeat(43), code_made_at: "2026-12-11T06:00:00Z" },
  })),
  saveSlotSettings: vi.fn(async () => ({ ok: true, data: {} })),
  bookJobSlot: vi.fn(),
  freeJobSlot: vi.fn(),
  loadFreeSlots: vi.fn(async () => []),
  loadCalendar: vi.fn(async () => []),
}));

const { BookingPage } = await import("./components/BookingPage");
const { BookingSettings } = await import("./components/BookingSettings");
const { JobSlotPanel } = await import("./components/JobSlotPanel");
const { loadFreeSlots } = await import("./server/actions");

const kind = ["check", "box"].join("");
const CODE = "a".repeat(43);
const view = {
  trade_name: "Demo Healthcare",
  branch_phone: "+914840000001",
  phone_code: "+91",
  booking_ahead_days: 14,
  workspaces: [
    {
      id: "w1",
      name: "Home sample collection",
      type: "home_service",
      slots: false,
      ahead_days: 14,
    },
  ],
  needs_pin: true,
  sms_ready: true,
  time_zone: "Asia/Kolkata",
};

afterEach(() => {
  cleanup();
  vi.unstubAllGlobals();
});

describe("the time slot on an order", () => {
  it("never says that a day is full when the slots could not be read", async () => {
    const slots = vi.mocked(loadFreeSlots);
    const panel = (
      <JobSlotPanel
        jobId="j"
        today="2026-12-26"
        canChange
        initial={{ slots_on: true, is_open: true, branch_id: "b", workspace_id: "w", slot: null }}
      />
    );
    slots.mockResolvedValueOnce(null);
    render(panel);
    expect((await screen.findByRole("alert")).textContent).toMatch(/could not be loaded/);
    cleanup();
    slots.mockRejectedValueOnce(new Error("offline"));
    render(panel);
    expect((await screen.findByRole("alert")).textContent).toMatch(/could not be loaded/);
  });
});

describe("the customer's booking page", () => {
  it("shows the trade name, HomeDesk and the mobile step, with no tick-box", () => {
    const { container } = render(
      <BookingPage code={CODE} state="open" view={view} timeZone="Asia/Kolkata" />,
    );
    expect(screen.getByText("Demo Healthcare")).toBeTruthy();
    expect(screen.getByText("Powered by HomeDesk")).toBeTruthy();
    expect(screen.getByLabelText("Mobile number")).toBeTruthy();
    expect(container.querySelector(`input[type="${kind}"]`)).toBeNull();
  });

  it("says please call with the branch phone when no SMS can be sent", () => {
    render(
      <BookingPage
        code={CODE}
        state="open"
        view={{ ...view, sms_ready: false }}
        timeZone="Asia/Kolkata"
      />,
    );
    expect(screen.getByText("Please call us to book")).toBeTruthy();
    expect(screen.getByRole("link", { name: "Call +91 484 000 0001" }).getAttribute("href")).toBe(
      "tel:+914840000001",
    );
  });

  it("sends the code and moves to the code step; a hidden field stays empty", async () => {
    const fetchMock = vi.fn(
      async () => new Response(JSON.stringify({ state: "sent", otpId: "o1" })),
    );
    vi.stubGlobal("fetch", fetchMock);
    render(<BookingPage code={CODE} state="open" view={view} timeZone="Asia/Kolkata" />);
    fireEvent.change(screen.getByLabelText("Mobile number"), { target: { value: "9811111111" } });
    fireEvent.click(screen.getByRole("button", { name: "Send code" }));
    await waitFor(() => expect(screen.getByLabelText("6-digit code")).toBeTruthy());
    const call = fetchMock.mock.calls[0] as unknown as [string, RequestInit];
    expect(call[0]).toBe(`/api/b/${CODE}/send`);
    const body = JSON.parse(String(call[1].body)) as Record<string, unknown>;
    expect(body.mobile).toBe("+919811111111");
    expect(body.website).toBe("");
  });

  it("shows closed and not-found states plainly", () => {
    render(<BookingPage code={CODE} state="off" view={{}} timeZone="UTC" />);
    expect(screen.getByText("Booking is closed")).toBeTruthy();
    cleanup();
    render(<BookingPage code={CODE} state="not_found" view={{}} timeZone="UTC" />);
    expect(screen.getByText("Link not found")).toBeTruthy();
  });
});

describe("booking settings", () => {
  const settings = {
    booking_link_on: false,
    appointments_on: true,
    is_owner: false,
    branches: [
      {
        id: "b1",
        name: "Central Clinic",
        trade_name: "Demo Healthcare",
        link: {
          is_on: true,
          code_made_at: "2026-12-10T05:00:00Z",
          workspace_ids: [],
          booking_ahead_days: 14,
          daily_limit_per_mobile: 3,
        },
        workspaces: [
          {
            id: "w1",
            name: "Lab",
            is_slots_on: false,
            slot_minutes: 60,
            jobs_per_slot: 2,
            booking_ahead_days: 14,
          },
        ],
      },
    ],
  };

  it("uses switches only, greys the company switches for non-Owners and shows the link", () => {
    const { container } = render(<BookingSettings initial={settings} />);
    expect(container.querySelector(`input[type="${kind}"]`)).toBeNull();
    const company = screen.getByRole("switch", { name: "Booking link" });
    expect(company.hasAttribute("disabled")).toBe(true);
    expect(screen.getByText("Only the Owner can change these two switches.")).toBeTruthy();
    expect(screen.getByRole("switch", { name: "Use time slots" })).toBeTruthy();
  });

  it("never shows a stored code, and shows a new code once with a copy-now note", async () => {
    const { container } = render(<BookingSettings initial={settings} />);
    expect(container.textContent).not.toContain("/b/");
    expect(screen.getByText(/link was made on 10 Dec 2026/)).toBeTruthy();
    expect(screen.getByText(/keeps only a scrambled copy/)).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Make a new link" }));
    expect(screen.getByText(/current link stops working at once/)).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Keep the current link" }));
    expect(screen.queryByText(/current link stops working at once/)).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: "Make a new link" }));
    fireEvent.click(screen.getByRole("button", { name: "Yes, make a new link" }));
    await waitFor(() => expect(screen.getByText(new RegExp(`/b/${"d".repeat(43)}$`))).toBeTruthy());
    expect(screen.getByText(/shown only this once/)).toBeTruthy();
  });

  it("saving an existing link does not bring a code back", async () => {
    const { container } = render(<BookingSettings initial={settings} />);
    fireEvent.click(screen.getAllByRole("button", { name: "Save" })[0]!);
    await waitFor(() => expect(screen.getByText(/link was made on 11 Dec 2026/)).toBeTruthy());
    expect(container.textContent).not.toContain("/b/");
  });
});
