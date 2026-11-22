/** The tenant's own word for a customer, e.g. "Patient" / "Patients". */
export interface CustomerLabel {
  singular: string;
  plural: string;
}

/** The neutral word used until the tenant's settings are read (sample data, tests). */
export const sampleCustomerLabel: CustomerLabel = { singular: "Customer", plural: "Customers" };

/**
 * Values that fill {label}, {labelLower}, {plural} and {pluralLower} in language text. Used by the
 * customer screens and by the menu (the staff layout passes them to the app shell).
 */
export function customerLabelVars(label: CustomerLabel): Record<string, string> {
  return {
    label: label.singular,
    labelLower: label.singular.toLowerCase(),
    plural: label.plural,
    pluralLower: label.plural.toLowerCase(),
  };
}
