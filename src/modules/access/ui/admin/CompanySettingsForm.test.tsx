import { fireEvent, render, screen, waitFor, within } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";
import type { RegionCountry } from "@/core/regional/formats";
import type { CompanySettings } from "../../server/admin-data";
import { CompanySettingsForm } from "./CompanySettingsForm";

vi.mock("next/navigation", () => ({ useRouter: () => ({ push: vi.fn(), refresh: vi.fn() }) }));

const country = (code: string, name: string, financialYearStartMonth: number): RegionCountry => ({
  code,
  name,
  phoneCode: "+91",
  timeZone: "Asia/Kolkata",
  currencyCode: "INR",
  timeFormat: "12h",
  dateFormat: "DD/MM/YYYY",
  numberFormat: "indian",
  financialYearStartMonth,
});
const company: CompanySettings = {
  legalName: "Demo Company Private Limited",
  displayName: "Demo Company",
  organisationId: "1234567890",
  currencyCode: "INR",
  timeZone: "Asia/Kolkata",
  phoneCountryCode: "+91",
  signInMethod: "password",
  isOwnPasswordChangeAllowed: true,
  idleSignOutMinutes: 60,
  isFrontDeskHubTenantWide: false,
  isContactSharingOn: true,
  cashOverdueAfterHours: 12,
  externalDriverCashLimitAmount: "5000",
  cancellationControl: "any_staff_with_reason",
  supportName: "Help Desk",
  supportEmail: "help@demo.test",
  supportPhone: "+919800000101",
  countryCode: "IN",
  stateCode: "",
  timeFormat: "12h",
  dateFormat: "DD/MM/YYYY",
  numberFormat: "indian",
  financialYearStartMonth: null,
  registeredAddress: {
    line1: "",
    line2: "",
    line3: "",
    city: "",
    stateCode: "",
    countryCode: "",
    postalCode: "",
  },
};
const open = (props: Partial<Parameters<typeof CompanySettingsForm>[0]> = {}) => {
  const save = vi.fn(async () => ({ ok: true as const, data: { ok: true as const } }));
  render(
    <CompanySettingsForm
      initial={company}
      canEdit
      save={save}
      countries={[country("IN", "India", 4), country("AU", "Australia", 7)]}
      states={[]}
      {...props}
    />,
  );
  return save;
};
const region = () => screen.getByRole("form", { name: "Country and formats" });
const month = () =>
  within(region()).getByRole("combobox", { name: /^Financial year/ }) as HTMLSelectElement;
const submit = (name: string) => fireEvent.submit(screen.getByRole("form", { name }));

describe("the financial year in the company profile (standard 2.3, DL-5865)", () => {
  it("starts in the usual month of the country, and is not stored until somebody chooses", async () => {
    const save = open();
    expect(month().selectedOptions[0]?.textContent).toBe("April");
    submit("Names");
    await waitFor(() => expect(save).toHaveBeenCalled());
    expect(save.mock.calls[0]).toEqual([
      expect.objectContaining({ financialYearStartMonth: null }),
      expect.anything(),
    ]);
  });
  it("offers the month of a newly chosen country, and saves the one that is picked", async () => {
    const save = open();
    fireEvent.change(within(region()).getByRole("combobox", { name: /^Country/ }), {
      target: { value: "AU" },
    });
    expect(month().selectedOptions[0]?.textContent).toBe("July");
    fireEvent.change(month(), { target: { value: "1" } });
    submit("Country and formats");
    await waitFor(() => expect(save).toHaveBeenCalled());
    expect(save.mock.calls[0]).toEqual([
      expect.objectContaining({ countryCode: "AU", financialYearStartMonth: 1 }),
      expect.anything(),
    ]);
  });
  it("shows the stored month, closed for people who may only look", () => {
    open({ initial: { ...company, financialYearStartMonth: 10 }, canEdit: false });
    expect(month().selectedOptions[0]?.textContent).toBe("October");
    expect(month().disabled).toBe(true);
  });
});
