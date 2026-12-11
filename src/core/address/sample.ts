// Sample country and state lists for tests and stand-in screens (the real lists come from the
// database: region_countries, region_states). Not used by the product.
import type { AddressCatalogue, AddressDefaults } from "./model";

export const sampleAddressCatalogue: AddressCatalogue = {
  countries: [
    {
      code: "IN",
      name: "India",
      phoneCode: "+91",
      timeZone: "Asia/Kolkata",
      currencyCode: "INR",
      timeFormat: "12h",
      dateFormat: "DD/MM/YYYY",
      numberFormat: "indian",
      postalLabel: "pin_code",
      postalPattern: "^[1-9][0-9]{5}$",
      postalExample: "682001",
      hasStates: true,
    },
    {
      code: "AE",
      name: "United Arab Emirates",
      phoneCode: "+971",
      timeZone: "Asia/Dubai",
      currencyCode: "AED",
      timeFormat: "12h",
      dateFormat: "DD/MM/YYYY",
      numberFormat: "comma_dot",
      postalLabel: "postal_code",
      postalPattern: null,
      postalExample: null,
      hasStates: true,
    },
    {
      code: "GB",
      name: "United Kingdom",
      phoneCode: "+44",
      timeZone: "Europe/London",
      currencyCode: "GBP",
      timeFormat: "24h",
      dateFormat: "DD/MM/YYYY",
      numberFormat: "comma_dot",
      postalLabel: "postcode",
      postalPattern: "^[A-Z]{1,2}[0-9][A-Z0-9]? ?[0-9][A-Z]{2}$",
      postalExample: "SW1A 1AA",
      hasStates: false,
    },
    {
      code: "US",
      name: "United States",
      phoneCode: "+1",
      timeZone: "America/New_York",
      currencyCode: "USD",
      timeFormat: "12h",
      dateFormat: "MM/DD/YYYY",
      numberFormat: "comma_dot",
      postalLabel: "zip_code",
      postalPattern: "^[0-9]{5}(-[0-9]{4})?$",
      postalExample: "10001",
      hasStates: true,
    },
  ],
  states: [
    { code: "IN-KL", countryCode: "IN", name: "Kerala" },
    { code: "IN-TN", countryCode: "IN", name: "Tamil Nadu" },
    { code: "AE-DU", countryCode: "AE", name: "Dubai" },
    { code: "US-NY", countryCode: "US", name: "New York" },
    { code: "US-CA", countryCode: "US", name: "California" },
  ],
};

export const sampleAddressDefaults: AddressDefaults = { countryCode: "IN", stateCode: "IN-KL" };
