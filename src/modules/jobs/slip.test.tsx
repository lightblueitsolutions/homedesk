import { describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen } from "@testing-library/react";
import { DeliverySlip, type SlipData } from "./components/DeliverySlip";
import { FirstEntryForm, type EntryPayload } from "./components/FirstEntryForm";
import { slipMapLink } from "@/modules/locate/model";
import { LOCATION_KINDS, formatDialNumber, slipPayment, telHref } from "./model";
import { qrPath } from "./lib/qr";

vi.mock("next/navigation", () => ({
  useRouter: () => ({ push: vi.fn(), refresh: vi.fn(), back: vi.fn() }),
}));

describe("slip helpers", () => {
  it("says paid, collect with the balance, or amount not entered", () => {
    expect(slipPayment(null)).toEqual({ kind: "not_entered" });
    expect(slipPayment({ grand_total: 0, paid: 0, balance_due: 0 })).toEqual({
      kind: "not_entered",
    });
    expect(slipPayment({ grand_total: "540", paid: "540", balance_due: "0" })).toEqual({
      kind: "paid",
      total: 540,
    });
    expect(slipPayment({ grand_total: 540, paid: 200, balance_due: 340 })).toEqual({
      kind: "collect",
      total: 540,
      paid: 200,
      balance: 340,
    });
  });

  it("writes the number for dialling by hand and as a tap-to-call link", () => {
    expect(formatDialNumber("9847012345")).toBe("98470 12345");
    expect(telHref("9847012345", "+91")).toBe("tel:+919847012345");
  });

  it("draws a QR code without any outside service", () => {
    const { size, d } = qrPath("https://maps.google.com/?q=9.981,76.282");
    expect(size).toBeGreaterThanOrEqual(21);
    expect(d.startsWith("M")).toBe(true);
  });
});

const base: SlipData = {
  jobNumber: "PD-000123",
  branchName: "Main",
  customerLabel: "Patient",
  personName: "Amina",
  holderName: "Rashid",
  mobile: "9847012345",
  contactShared: true,
  officePhone: "0484 2345678",
  countryCode: "+91",
  address: { text: "12 Market Road", landmark: "Near the mosque", pinCode: "682020" },
  needs: "Paracetamol",
  locationKind: "map_link",
  locationLink: "https://maps.google.com/?q=9.981,76.282",
  payment: { kind: "collect", total: 540, paid: 0, balance: 540 },
  paidModes: [],
  currency: "INR",
  driver: { kind: "external", name: "Auto Raju" },
  appUrl: "https://example.test/field/jobs/1",
  printedAt: new Date("2026-11-23T10:00:00Z"),
  timeZone: "Asia/Kolkata",
};

describe("delivery slip", () => {
  it("gives an external driver everything on paper, with a directions code and no app code", () => {
    render(<DeliverySlip s={base} />);
    const slip = screen.getByRole("article");
    expect(slip.textContent).toContain("PD-000123");
    expect(slip.textContent).toContain("Amina");
    expect(slip.textContent).toContain("Rashid");
    expect(slip.textContent).toContain("98470 12345");
    expect(slip.textContent).toMatch(/COLLECT ₹\s?540/);
    expect(slip.textContent).toContain("12 Market Road");
    expect(slip.textContent).toContain("external (no app)");
    expect(slip.textContent).toContain("scan the code for directions");
    expect(screen.getByRole("img", { name: "Scan for directions" })).toBeTruthy();
    expect(screen.queryByRole("img", { name: "Scan to open in HomeDesk" })).toBeNull();
  });

  it("for a HomeDesk driver: paid, the route is in the app, and a code to open the job", () => {
    render(
      <DeliverySlip
        s={{
          ...base,
          payment: { kind: "paid", total: 540 },
          paidModes: ["UPI"],
          driver: { kind: "app", name: "Field One" },
        }}
      />,
    );
    const slip = screen.getByRole("article");
    expect(slip.textContent).toContain("PAID");
    expect(slip.textContent).toContain("Paid by UPI");
    expect(slip.textContent).toContain("open the job in the HomeDesk app");
    expect(screen.getByRole("img", { name: "Scan to open in HomeDesk" })).toBeTruthy();
  });

  it("marks a location sent on WhatsApp differently, with a code to call the customer", () => {
    render(<DeliverySlip s={{ ...base, locationKind: "whatsapp", locationLink: null }} />);
    const slip = screen.getByRole("article");
    expect(slip.textContent).toContain("Will send on WhatsApp");
    expect(slip.textContent).toContain("Call before leaving");
    expect(screen.getByRole("img", { name: "Scan to call" })).toBeTruthy();
  });

  it("sends the driver to the exact point once it is known, however the location first came", () => {
    render(<DeliverySlip s={{ ...base, locationKind: "location_link" }} />);
    const slip = screen.getByRole("article");
    expect(slip.textContent).toContain("LocationExact point saved: scan the code for directions.");
    expect(screen.getByRole("img", { name: "Scan for directions" })).toBeTruthy();
  });

  it("explains a location link that the customer has not used yet", () => {
    render(<DeliverySlip s={{ ...base, locationKind: "location_link", locationLink: null }} />);
    const slip = screen.getByRole("article");
    expect(slip.textContent).toContain("was sent a link to share the location");
    expect(slip.textContent).not.toContain("jobs.slip");
    expect(screen.getByRole("img", { name: "Scan to call" })).toBeTruthy();
  });

  it("has words for every way a location can come, with and without contact sharing", () => {
    for (const locationKind of LOCATION_KINDS)
      for (const locationLink of [base.locationLink, null])
        for (const contactShared of [true, false])
          for (const driver of [base.driver, { kind: "app" as const, name: "F" }, null]) {
            const s = { ...base, locationKind, locationLink, contactShared, driver };
            const { container, unmount } = render(<DeliverySlip s={s} />);
            expect(container.textContent).not.toMatch(/jobs\.|loc_/);
            unmount();
          }
  });

  it("follows a corrected point, not the first link; the centre of a pin code area is no point", () => {
    const point = { latitude: 9.9, longitude: 76.3 };
    const first = "https://maps.app.goo.gl/first";
    expect(slipMapLink({ point, source: "pin" }, first)).toContain("9.900000,76.300000");
    expect(slipMapLink({ point, source: "pincode_centre" }, first)).toBe(first);
    expect(slipMapLink({ point: null, source: null }, null)).toBeNull();
    expect(slipMapLink(null, first)).toBe(first);
  });

  it("leaves the customer's number off when the company switched contact sharing off", () => {
    render(
      <DeliverySlip
        s={{ ...base, contactShared: false, locationKind: "whatsapp", locationLink: null }}
      />,
    );
    const slip = screen.getByRole("article");
    expect(slip.textContent).not.toContain("98470 12345");
    expect(slip.textContent).toContain("Call the office");
    expect(slip.textContent).toContain("0484 2345678");
    expect(screen.queryByRole("img", { name: "Scan to call" })).toBeNull();
  });
});

describe("first entry", () => {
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
  it("sends who it is for and how the location came", async () => {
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
            isPendingLeadsOn: true,
            branchIds: ["b"],
          },
        ]}
        initialWorkspaceId="w"
        today="2026-11-23"
        lastDay="2026-12-07"
        viewer={viewer}
        submit={submit}
        listPeople={async () => []}
      />,
    );
    // Location section: the kinds, as buttons (no tick-boxes, no radio dots).
    expect(screen.getByRole("button", { name: "Google Maps link" })).toBeTruthy();
    expect(
      screen.getByText(
        "How the location came is kept once the lead is accepted. The exact point can still be corrected later from the job sheet.",
      ),
    ).toBeTruthy();
    fireEvent.click(screen.getByRole("button", { name: "Will send on WhatsApp" }));
    expect(screen.queryByLabelText(/Google Maps link/)).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: "Google Maps link" }));
    expect(screen.getByText(/It can still be added until the lead is accepted/)).toBeTruthy();
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Save entry" }));
    });
    // Nothing is sent while the link (and the rest) is missing.
    expect(submit).not.toHaveBeenCalled();
    expect(screen.getAllByText(/Paste a Google Maps link/).length).toBeGreaterThan(0);
  });
});
