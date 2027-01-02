import { describe, expect, it, vi } from "vitest";
import { act, fireEvent, render, screen } from "@testing-library/react";
import { PhoneMaskProvider } from "@/core/phone/PhoneMaskProvider";
import { setBrowserPhoneMask } from "@/core/phone/mask";
import { DeliverySlip, type SlipData } from "./components/DeliverySlip";
import { FirstEntryForm, type EntryPayload } from "./components/FirstEntryForm";
import { slipMapLink } from "@/modules/locate/model";
import { bindFormats, FALLBACK_REGIONAL } from "@/core/regional/bound";
import { formatDialNumber, telHref } from "./dial";
import { LOCATION_KINDS, slipPayment } from "./model";
import { qrPath } from "./lib/qr";

vi.mock("@/core/maps/count-load", () => ({ countMapLoad: () => Promise.resolve() }));
vi.mock("next/navigation", () => ({
  useRouter: () => ({ push: vi.fn(), refresh: vi.fn(), back: vi.fn() }),
}));

const formats = bindFormats(FALLBACK_REGIONAL);
describe("slip helpers", () => {
  it("says paid, collect with the balance, amount not entered, or amount not shown", () => {
    expect(slipPayment(null)).toEqual({ kind: "hidden" });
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
};

describe("delivery slip", () => {
  it("gives an external driver everything on paper, with a directions code and no app code", () => {
    render(<DeliverySlip formats={formats} s={base} />);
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
        formats={formats}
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
    render(
      <DeliverySlip
        formats={formats}
        s={{ ...base, locationKind: "whatsapp", locationLink: null }}
      />,
    );
    const slip = screen.getByRole("article");
    expect(slip.textContent).toContain("Will send on WhatsApp");
    expect(slip.textContent).toContain("Call before leaving");
    expect(screen.getByRole("img", { name: "Scan to call" })).toBeTruthy();
  });

  it("sends the driver to the exact point once it is known, however the location first came", () => {
    render(<DeliverySlip formats={formats} s={{ ...base, locationKind: "location_link" }} />);
    const slip = screen.getByRole("article");
    expect(slip.textContent).toContain("LocationExact point saved: scan the code for directions.");
    expect(screen.getByRole("img", { name: "Scan for directions" })).toBeTruthy();
  });

  it("explains a location link that the customer has not used yet", () => {
    render(
      <DeliverySlip
        formats={formats}
        s={{ ...base, locationKind: "location_link", locationLink: null }}
      />,
    );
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
            const { container, unmount } = render(<DeliverySlip formats={formats} s={s} />);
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
        formats={formats}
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

  const open = (over: Partial<React.ComponentProps<typeof FirstEntryForm>> = {}) => {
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
          { id: "x", name: "Lab", type: "service", isPendingLeadsOn: true, branchIds: ["b"] },
        ]}
        initialWorkspaceId={null}
        today="2026-11-23"
        lastDay="2026-12-07"
        viewer={viewer}
        submit={submit}
        listPeople={async () => []}
        {...over}
      />,
    );
    return submit;
  };
  const save = () =>
    act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Save entry" }));
    });
  /** The error written under the box with this label. */
  const errorOf = (label: string | RegExp) =>
    screen.getByLabelText(label).closest(".hd-field")?.querySelector(".hd-field__error")
      ?.textContent ?? "";

  it("shows an error on every empty required box, the mobile number first and in view", async () => {
    const submit = open({ initialWorkspaceId: null });
    await save();
    expect(errorOf("Mobile")).toContain("Type the customer's mobile number.");
    expect(errorOf(/^Name/)).toContain("Type the customer's name.");
    expect(errorOf(/^What is needed/)).toContain("Write what is needed.");
    expect(screen.getByText("Switch on at least one workspace.")).toBeTruthy();
    expect(document.activeElement).toBe(screen.getByLabelText("Mobile"));
    expect(submit).not.toHaveBeenCalled();
  });

  it("tells an unfinished number from an empty one, and clears once it is right", async () => {
    open();
    fireEvent.change(screen.getByLabelText("Mobile"), { target: { value: "98470" } });
    await save();
    expect(errorOf("Mobile")).toContain("Type a complete mobile number.");
    fireEvent.change(screen.getByLabelText("Mobile"), { target: { value: "9847012345" } });
    expect(errorOf("Mobile")).toBe("");
  });

  const type = (label: string | RegExp, value: string) =>
    fireEvent.change(screen.getByLabelText(label), { target: { value } });
  const lab = {
    id: "x",
    name: "Lab",
    type: "service" as const,
    isPendingLeadsOn: true,
    branchIds: ["b"],
  };
  /** A service at the branch: no address and no location, so only the who and the what are left. */
  const atBranch = (over: Partial<React.ComponentProps<typeof FirstEntryForm>> = {}) => {
    const submit = open({ workspaces: [lab], initialWorkspaceId: "x", ...over });
    fireEvent.click(screen.getByRole("switch", { name: "At the customer's home" }));
    type(/^Name/, "Asha");
    fireEvent.change(document.querySelector("textarea")!, { target: { value: "Blood test" } });
    return submit;
  };

  it("saves a complete entry for the last day that can be booked", async () => {
    const submit = atBranch();
    type("Mobile", "9847012345");
    type(/^Requested/, "2026-12-07");
    await save();
    expect(submit).toHaveBeenCalledTimes(1);
    expect(submit.mock.calls[0]![0]).toMatchObject({
      mobile: "+919847012345",
      requestedOn: "2026-12-07",
      locationKind: "none",
    });
  });

  it("saves for today, with the older plain number a lead brings", async () => {
    const submit = atBranch({ initialMobile: "9847012345" });
    await save();
    expect(submit).toHaveBeenCalledTimes(1);
  });

  it("sends nothing without the number, and saves when the customer has none to give", async () => {
    const submit = atBranch();
    await save();
    expect(submit).not.toHaveBeenCalled();
    fireEvent.click(screen.getByRole("switch", { name: "Mobile number pending" }));
    await save();
    expect(submit).toHaveBeenCalledTimes(1);
    expect(submit.mock.calls[0]![0]).toMatchObject({ mobile: null, isNumberPending: true });
  });

  it("names every location choice on offer, the location link too when the company has it", async () => {
    open({ initialWorkspaceId: "w", locate: { on: true, countryCode: "+91" } });
    await save();
    expect(
      screen.getByText(
        "Choose how the location came: Google Maps link, Location link (customer shares from their phone), Will send on WhatsApp or Typed address only.",
      ),
    ).toBeTruthy();
  });

  it("does not name the location link when the company has it off", async () => {
    open({ initialWorkspaceId: "w" });
    await save();
    expect(
      screen.getByText(
        "Choose how the location came: Google Maps link, Will send on WhatsApp or Typed address only.",
      ),
    ).toBeTruthy();
  });

  it("asks for the call-back date and a requested date in range", async () => {
    open({ initialWorkspaceId: "w" });
    fireEvent.change(screen.getByLabelText(/^Requested/), { target: { value: "2026-11-01" } });
    fireEvent.click(screen.getByRole("switch", { name: /not ready/ }));
    fireEvent.change(screen.getByLabelText(/^Call back on/), { target: { value: "" } });
    await save();
    expect(errorOf(/^Requested/)).toContain("today or within 14 days");
    expect(errorOf(/^Call back on/)).toContain("call-back date");
  });

  it("keeps the full number on paper when the company hides numbers on screen (DL-3471)", () => {
    const { container } = render(
      <PhoneMaskProvider masked>
        <DeliverySlip
          formats={formats}
          s={{ ...base, contactShared: true, mobile: "+919847012345" }}
        />
      </PhoneMaskProvider>,
    );
    setBrowserPhoneMask(false);
    expect(container.textContent).toContain("+91 98470 12345");
  });
});
