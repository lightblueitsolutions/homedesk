import { describe, expect, it } from "vitest";
import { useState } from "react";
import { fireEvent, render, screen } from "@testing-library/react";
import { AddressForm, AddressSetupProvider } from "./AddressForm";
import {
  addressProblems,
  cleanAddress,
  composeAddress,
  emptyAddress,
  fromColumns,
  normalisePostal,
  withCountry,
  type AddressParts,
} from "./model";
import { sampleAddressCatalogue as cat, sampleAddressDefaults } from "./sample";

const ok: AddressParts = {
  line1: "12 MG Road",
  line2: "",
  line3: "",
  city: "Kochi",
  stateCode: "IN-KL",
  countryCode: "IN",
  postalCode: "682016",
};

describe("address rules (standard 12.5)", () => {
  it("a full Indian address has no problems", () => {
    expect(addressProblems(ok, cat)).toEqual({});
  });

  it("line 1, city and country are required", () => {
    expect(addressProblems({ ...ok, line1: " ", city: "" }, cat)).toEqual({
      line1: "address_line1_invalid",
      city: "address_city_invalid",
    });
    expect(addressProblems({ ...ok, countryCode: "" }, cat)).toEqual({
      countryCode: "address_country_invalid",
    });
  });

  it("the state is required where the country has states, and must be from its list", () => {
    expect(addressProblems({ ...ok, stateCode: "" }, cat).stateCode).toBe("address_state_invalid");
    expect(addressProblems({ ...ok, stateCode: "US-NY" }, cat).stateCode).toBe(
      "address_state_invalid",
    );
    // No states in the country: a typed region is optional.
    const gb = { ...ok, countryCode: "GB", stateCode: "", postalCode: "SW1A 1AA" };
    expect(addressProblems(gb, cat)).toEqual({});
  });

  it("the postal code follows the country's pattern; a country without one takes none", () => {
    expect(addressProblems({ ...ok, postalCode: "68201" }, cat).postalCode).toBe(
      "address_postal_invalid",
    );
    expect(addressProblems({ ...ok, postalCode: "682 016" }, cat)).toEqual({});
    const us = { ...ok, countryCode: "US", stateCode: "US-NY", postalCode: "10001-1234" };
    expect(addressProblems(us, cat)).toEqual({});
    const ae = { ...ok, countryCode: "AE", stateCode: "AE-DU", postalCode: "" };
    expect(addressProblems(ae, cat)).toEqual({});
    expect(addressProblems({ ...ae, postalCode: "12345" }, cat).postalCode).toBe(
      "address_postal_invalid",
    );
  });

  it("an optional address left empty has no problems; country defaults do not count as typing", () => {
    expect(addressProblems(emptyAddress(sampleAddressDefaults), cat, false)).toEqual({});
    expect(
      addressProblems({ ...emptyAddress(sampleAddressDefaults), city: "Kochi" }, cat, false),
    ).not.toEqual({});
  });

  it("postal codes are stored trimmed, upper case, without spaces where the form has none", () => {
    const india = cat.countries.find((c) => c.code === "IN");
    const uk = cat.countries.find((c) => c.code === "GB");
    expect(normalisePostal(" 682 016 ", india)).toBe("682016");
    expect(normalisePostal("sw1a   1aa", uk)).toBe("SW1A 1AA");
  });

  it("changing the country clears the state and drops a postal code the new country does not use", () => {
    expect(withCountry(ok, "US", cat)).toMatchObject({
      countryCode: "US",
      stateCode: "",
      postalCode: "682016",
    });
    expect(withCountry(ok, "AE", cat)).toMatchObject({ stateCode: "", postalCode: "" });
    expect(withCountry(ok, "IN", cat)).toBe(ok);
  });

  it("composes the one line like the database, and reads older rows into line 1", () => {
    expect(composeAddress({ ...ok, line2: "Near park" }, cat)).toBe(
      "12 MG Road, Near park, Kochi, Kerala",
    );
    expect(
      fromColumns({ address_text: "Old full address, Kochi", pin_code: "682001" }),
    ).toMatchObject({
      line1: "Old full address, Kochi",
      city: "",
      postalCode: "682001",
    });
    expect(
      cleanAddress({ ...ok, line1: "  12 MG Road ", postalCode: "682 016" }, cat),
    ).toMatchObject({
      line1: "12 MG Road",
      postalCode: "682016",
    });
  });
});

function Harness({ initial }: { initial: AddressParts }) {
  const [v, setV] = useState(initial);
  return (
    <AddressSetupProvider catalogue={cat} defaults={sampleAddressDefaults}>
      <AddressForm value={v} onChange={setV} />
      <output data-testid="value">{JSON.stringify(v)}</output>
    </AddressSetupProvider>
  );
}

const value = () => JSON.parse(screen.getByTestId("value").textContent ?? "{}") as AddressParts;

describe("the shared address form", () => {
  it("names the postal code after the country and offers the country's state list", () => {
    render(<Harness initial={ok} />);
    expect(screen.getByLabelText(/^PIN code/)).toBeTruthy();
    const state = screen.getByLabelText(/^State \/ region/) as HTMLSelectElement;
    expect([...state.options].map((o) => o.textContent)).toContain("Kerala");
    fireEvent.change(screen.getByLabelText(/^Country/), { target: { value: "US" } });
    expect(screen.getByLabelText(/^ZIP code/)).toBeTruthy();
    expect(value().stateCode).toBe("");
    const usState = screen.getByLabelText(/^State \/ region/) as HTMLSelectElement;
    expect([...usState.options].map((o) => o.textContent)).toContain("New York");
  });

  it("a country without states takes a typed region; one without postal codes hides the field", () => {
    render(<Harness initial={ok} />);
    fireEvent.change(screen.getByLabelText(/^Country/), { target: { value: "GB" } });
    expect(screen.getByLabelText(/^Postcode/)).toBeTruthy();
    expect((screen.getByLabelText(/^State \/ region/) as HTMLElement).tagName).toBe("INPUT");
    fireEvent.change(screen.getByLabelText(/^Country/), { target: { value: "AE" } });
    expect(screen.queryByLabelText(/^Postal code/)).toBeNull();
    expect(screen.getByText("This country does not use postal codes.")).toBeTruthy();
  });

  it("line 3 is behind Add line", () => {
    render(<Harness initial={ok} />);
    expect(screen.queryByLabelText(/^Address line 3/)).toBeNull();
    fireEvent.click(screen.getByRole("button", { name: "Add line" }));
    fireEvent.change(screen.getByLabelText(/^Address line 3/), { target: { value: "Block C" } });
    expect(value().line3).toBe("Block C");
    fireEvent.click(screen.getByRole("button", { name: "Remove line 3" }));
    expect(value().line3).toBe("");
  });

  it("has no checkbox", () => {
    const { container } = render(<Harness initial={ok} />);
    expect(container.querySelector('input[type="checkbox"]')).toBeNull();
  });
});
