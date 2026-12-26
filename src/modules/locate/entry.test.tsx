import { act, cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import { FirstEntryForm, type EntryPayload } from "@/modules/jobs/components/FirstEntryForm";
import { JobLocationPanel } from "./components/JobLocationPanel";

vi.mock("@/core/maps/count-load", () => ({ countMapLoad: () => Promise.resolve() }));
vi.mock("next/navigation", () => ({
  useRouter: () => ({ push: vi.fn(), refresh: vi.fn(), back: vi.fn() }),
}));

const viewer = {
  staffId: "s",
  isOwner: false,
  permissions: {
    view: true,
    edit: true,
    removeFlag: false,
    changeMobile: false,
    merge: false,
    anonymise: false,
    import: false,
    manageSettings: false,
  },
  label: { singular: "Patient", plural: "Patients" },
  countryCode: "+91",
};

function entry(on: boolean) {
  const submit = vi.fn(async (input: EntryPayload) => {
    void input;
    return { ok: true as const, data: { jobs: [{ id: "j", job_number: "PD-000001" }] } };
  });
  render(
    <FirstEntryForm
      branches={[{ id: "b", name: "Main" }]}
      workspaces={[
        {
          id: "w",
          name: "Pharmacy",
          type: "product_delivery",
          isPendingLeadsOn: false,
          branchIds: ["b"],
        },
      ]}
      initialWorkspaceId="w"
      today="2026-11-23"
      lastDay="2026-12-07"
      viewer={viewer}
      submit={submit}
      listPeople={async () => []}
      locate={{ on, countryCode: "+91" }}
    />,
  );
  return submit;
}

const LINK_KIND = "Location link (customer shares from their phone)";

describe("first entry: location by link", () => {
  afterEach(() => {
    cleanup();
    vi.unstubAllGlobals();
  });

  it("offers the link only when the company has it switched on", () => {
    entry(false);
    expect(screen.queryByRole("button", { name: LINK_KIND })).toBeNull();
    cleanup();
    entry(true);
    expect(screen.getByRole("button", { name: LINK_KIND })).toBeTruthy();
  });

  it("needs the link sent before saving, and sends it for this branch", async () => {
    const fetchMock = vi.fn(async (...args: [url: string, init?: RequestInit]) => {
      const url = args[0];
      if (url === "/api/locate/new_link")
        return new Response(
          JSON.stringify({
            link: {
              requestId: "r",
              url: `https://x.test/l/${"a".repeat(43)}`,
              expiresAt: "2026-11-24T10:00:00Z",
              tradeName: "Main Pharmacy",
              countryCode: "91",
              mobile: null,
            },
          }),
          { status: 200 },
        );
      return new Response("{}", { status: 404 });
    });
    vi.stubGlobal("fetch", fetchMock);
    Object.defineProperty(navigator, "clipboard", {
      value: { writeText: vi.fn(async () => undefined) },
      configurable: true,
    });
    const submit = entry(true);
    fireEvent.click(screen.getByRole("button", { name: LINK_KIND }));
    // No number typed yet: WhatsApp to "the number typed" waits for it.
    const wa = screen.getByRole("button", {
      name: "Send location link on WhatsApp",
    }) as HTMLButtonElement;
    expect(wa.disabled).toBe(true);
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Save entry" }));
    });
    expect(submit).not.toHaveBeenCalled();
    expect(screen.getByText(/Send the location link first/)).toBeTruthy();

    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Copy link" }));
    });
    const [url, init] = fetchMock.mock.calls.find((c) => c[0] === "/api/locate/new_link")!;
    expect(url).toBe("/api/locate/new_link");
    expect(JSON.parse((init as RequestInit).body as string)).toEqual({
      branchId: "b",
      channel: "copy",
      requestKey: expect.any(String),
    });
    expect(screen.getByText(/Message with the link copied/)).toBeTruthy();
    expect(screen.getByText(/Waiting for the customer/)).toBeTruthy();
    expect(screen.queryByText(/Send the location link first/)).toBeNull();
  });
});

describe("order location panel", () => {
  afterEach(cleanup);
  const base = {
    jobId: "j",
    hasAddress: true,
    point: { latitude: 9.981, longitude: 76.282 },
    source: "customer_link",
    canChange: true,
    isFeatureOn: true,
    countryCode: "91",
    mobile: "9811100001",
    linkMissing: false,
    openLink: null,
    history: [
      {
        id: "h",
        source: "customer_link" as const,
        point: { latitude: 9.981, longitude: 76.282 },
        at: "2026-11-23T10:00:00Z",
        by: null,
      },
    ],
  };

  it("shows the point, coordinates and Open in Maps, and the ways to change it", () => {
    render(<JobLocationPanel data={base} />);
    expect(screen.getAllByText("From the customer's phone").length).toBeGreaterThan(0);
    expect(screen.getAllByText(/9\.981000, 76\.282000/).length).toBeGreaterThan(0);
    const open = screen.getByRole("link", { name: "Open in Maps" }) as HTMLAnchorElement;
    expect(open.href).toContain("query=9.981000,76.282000");
    expect(screen.getByRole("button", { name: "Send location link on WhatsApp" })).toBeTruthy();
    expect(screen.getByRole("button", { name: "Place the pin on the map" })).toBeTruthy();
    expect(screen.getByRole("button", { name: "Paste a Google Maps link" })).toBeTruthy();
    expect(screen.getByText("Location history (1)")).toBeTruthy();
  });

  it("gives no way to the middle of a pin code area (DL-6215)", () => {
    render(<JobLocationPanel data={{ ...base, source: "pincode_centre", history: [] }} />);
    expect(screen.getByText(/only the pin code area/)).toBeTruthy();
    expect(screen.queryByRole("link", { name: "Open in Maps" })).toBeNull();
    expect(screen.queryByText(/9\.981000, 76\.282000/)).toBeNull();
  });

  it("only shows the point to someone who may not change the order", () => {
    render(<JobLocationPanel data={{ ...base, canChange: false }} />);
    expect(screen.getByRole("link", { name: "Open in Maps" })).toBeTruthy();
    expect(screen.queryByRole("button", { name: "Place the pin on the map" })).toBeNull();
    expect(screen.queryByRole("button", { name: "Send location link on WhatsApp" })).toBeNull();
  });

  it("says when the first entry's location link never reached the order", () => {
    render(
      <JobLocationPanel
        data={{ ...base, point: null, source: null, history: [], linkMissing: true }}

        variant="desk"
      />,
    );
    expect(screen.getByText(/did not reach this order/)).toBeTruthy();
  });

  it("on the phone: the point and a pin correction, no link sending", () => {
    render(<JobLocationPanel data={base} variant="phone" />);
    // The field screen has its own big "Open in maps" button, so the panel does not repeat it.
    expect(screen.queryByRole("link", { name: "Open in Maps" })).toBeNull();
    expect(screen.queryByRole("button", { name: "Send location link on WhatsApp" })).toBeNull();
    expect(screen.getByRole("button", { name: "Place the pin on the map" })).toBeTruthy();
  });
});
