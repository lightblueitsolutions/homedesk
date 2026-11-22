// What other modules may use from the customers module (the jobs module's first-entry form
// reuses the mobile lookup and the address fields).
export { CustomersProvider, useCustomers, useLabelled } from "./components/CustomersProvider";
export { MobileLookup, ExistingCustomerCard } from "./components/MobileLookup";
export {
  AddressFields,
  addressProblems,
  cleanAddress,
  emptyAddress,
} from "./components/AddressFields";
export { createSupabaseCustomersRepository } from "./data/supabase";
export type { CustomersRepository } from "./data/repository";
export type * from "./types";
export { normalisePhone, isCompleteMobile, formatPhone, maskPhone } from "./lib/phone";
export { customerLabelVars, sampleCustomerLabel } from "./lib/label";
export type { CustomerLabel } from "./lib/label";
