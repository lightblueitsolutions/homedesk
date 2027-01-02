export type CustomerStatus = "active" | "merged" | "anonymised";
export type Gender = "male" | "female" | "other" | "not_given";
export type Source = "walk_in" | "phone" | "whatsapp" | "referral" | "import" | "other";
export type AddressLabel = "home" | "work" | "other";
export type Tone = "neutral" | "info" | "warn" | "danger" | "brand";

export const SOURCES: Source[] = ["walk_in", "phone", "whatsapp", "referral", "import", "other"];
export const GENDERS: Gender[] = ["male", "female", "other", "not_given"];
export const ADDRESS_LABELS: AddressLabel[] = ["home", "work", "other"];
export const LAST_JOB_FILTERS = ["any", "7d", "30d", "90d", "over_90d", "never"] as const;
export type LastJobFilter = (typeof LAST_JOB_FILTERS)[number];
export const SORTS = ["recent", "name", "last_job"] as const;
export type Sort = (typeof SORTS)[number];

export interface FlagChip {
  flag_type_id: string;
  name: string;
  tone: Tone;
}

export interface FlagType {
  id: string;
  name: string;
  tone: Tone;
  is_active: boolean;
  /** A customer with this flag gets no recurring order and no call about one (DL-6103). */
  stops_contact?: boolean;
  sort_order: number;
}

export interface Customer {
  id: string;
  name: string;
  mobile: string | null;
  alternate_phone: string | null;
  gender: Gender;
  date_of_birth: string | null;
  preferred_branch_id: string | null;
  source: Source;
  status: CustomerStatus;
  merged_into_customer_id: string | null;
  last_job_at: string | null;
  created_at: string;
  created_by: string | null;
}

export interface Address {
  id: string;
  customer_id: string;
  label: AddressLabel;
  label_text: string | null;
  /** One line the database writes from the parts (standard 12.5); older rows: the old text. */
  address_text: string;
  /** Standard 12.5 parts. Older rows have the whole old text in line 1 and no city. */
  address_line1?: string | null;
  address_line2?: string | null;
  address_line3?: string | null;
  city?: string | null;
  state_code?: string | null;
  country_code?: string | null;
  map_link: string | null;
  landmark: string | null;
  /** Postal code of any country (the database name is kept). */
  pin_code: string | null;
  latitude: number | null;
  longitude: number | null;
  location_source: "map_link" | "pincode_centre" | "customer_link" | "pin" | null;
  is_default: boolean;
  deleted_at: string | null;
  erased_at: string | null;
  created_at: string;
}

export interface Note {
  id: string;
  customer_id: string;
  body: string;
  created_at: string;
  created_by: string | null;
  deleted_at: string | null;
  erased_at: string | null;
}

export interface CustomerFlag {
  id: string;
  customer_id: string;
  flag_type_id: string;
  created_at: string;
  removed_at: string | null;
  remove_reason: string | null;
}

export interface Attachment {
  id: string;
  customer_id: string;
  file_name: string | null;
  mime_type: string;
  size_bytes: number;
  storage_path: string;
  created_at: string;
  created_by: string | null;
  deleted_at: string | null;
  erased_at: string | null;
}

/** One row of the directory and of search results. */
export interface CustomerListRow {
  id: string;
  name: string;
  mobile: string | null;
  alternate_phone: string | null;
  status: CustomerStatus;
  merged_into_customer_id: string | null;
  preferred_branch_id: string | null;
  last_job_at: string | null;
  created_at: string;
  default_address: string | null;
  default_pin_code: string | null;
  flags: FlagChip[];
  total_count: number;
}

/** Extra directory columns for one page of customers (prototype match, DL-2200..2206). */
export interface CustomerListExtra {
  id: string;
  /** Orders the person may see: no pending leads, no cancelled orders, merged records included. */
  orders: number;
  /** Points balance; null when points are not shown to this person. */
  points: number | string | null;
  /** Has a membership running today; null when the Member chip is not shown to this person. */
  is_member: boolean | null;
}

export interface CustomerListExtras {
  points_on: boolean;
  members_on: boolean;
  rows: CustomerListExtra[];
}

/** The directory as it opens: its first page, and the lists its filters offer (DL-5744). */
export interface DirectoryStart {
  rows: CustomerListRow[];
  extras: CustomerListExtras;
  branches: BranchOption[];
  flagTypes: FlagType[];
}

/** The card shown when a mobile is typed (first-entry form and quick create). */
export interface CustomerCard {
  id: string;
  name: string;
  mobile: string | null;
  alternate_phone: string | null;
  status: CustomerStatus;
  last_job_at: string | null;
  preferred_branch_id: string | null;
  found_through_merged_id: string | null;
  flags: Array<FlagChip & { id: string }>;
  addresses: Array<
    Pick<
      Address,
      | "id"
      | "label"
      | "label_text"
      | "address_text"
      | "landmark"
      | "pin_code"
      | "map_link"
      | "latitude"
      | "longitude"
      | "is_default"
    >
  >;
}

export interface CustomerDetail {
  customer: Customer;
  addresses: Address[];
  notes: Note[];
  flags: CustomerFlag[];
  attachments: Attachment[];
}

export interface FindParams {
  query?: string;
  branchId?: string;
  flagTypeId?: string;
  lastJob?: LastJobFilter;
  sort?: Sort;
  limit?: number;
  offset?: number;
}

export interface AddressInput {
  label: AddressLabel;
  label_text?: string | null;
  /** Older callers only: one line, saved as line 1. Forms send the parts below. */
  address_text?: string;
  address_line1?: string;
  address_line2?: string | null;
  address_line3?: string | null;
  city?: string;
  state_code?: string | null;
  country_code?: string;
  map_link?: string | null;
  landmark?: string | null;
  pin_code: string;
  latitude?: number | null;
  longitude?: number | null;
  is_default?: boolean;
}

export interface NewCustomer {
  mobile: string;
  name: string;
  source: Source;
  preferred_branch_id?: string | null;
  alternate_phone?: string | null;
  gender?: Gender;
  date_of_birth?: string | null;
  address?: AddressInput | null;
}

export type CustomerEdit = Partial<
  Pick<
    Customer,
    "name" | "alternate_phone" | "gender" | "date_of_birth" | "preferred_branch_id" | "source"
  >
>;

export interface ImportResult {
  new: number;
  updated: number;
  errors: Array<{ line: number; message: string }>;
  dry_run: boolean;
}

export interface MergePreview {
  moves: Record<string, number>;
  kept_has: Record<string, number>;
  /** Money and other records that never change: they stay on the old record and are counted
   * for the kept one through the "merged into" link (DL-063). */
  stays_linked?: Record<string, number>;
}

/** An order or a lead that must be finished before a customer's details can be removed (DL-6048). */
export interface OpenWork {
  kind: "order" | "lead";
  id: string;
  /** The order number; a lead has none. */
  number: string | null;
  branch_name: string;
  since: string;
  can_open: boolean;
}

export interface OpenWorkAnswer {
  work: OpenWork[];
  /** How much more is open that this person may not see: no numbers and no names. */
  not_shown: number;
}

/** A stored file still waiting to be deleted after a customer's details were removed (DL-053). */
export interface FileRemoval {
  id: string;
  customer_id: string;
  status: "pending" | "failed";
  attempts: number;
  last_error: string | null;
  last_attempt_at: string | null;
}

export interface BranchOption {
  id: string;
  name: string;
}

/** Who is looking, and what they may do. The database checks every action again. */
export interface Viewer {
  staffId: string | null;
  isOwner: boolean;
  permissions: {
    view: boolean;
    edit: boolean;
    removeFlag: boolean;
    changeMobile: boolean;
    merge: boolean;
    anonymise: boolean;
    import: boolean;
    manageSettings: boolean;
  };
  label: { singular: string; plural: string };
  countryCode: string;
}

/** The code of a change that met no record: gone, another company's, or not the person's to change. */
export const NOT_FOUND = "not_found";

/** A database refusal with its code, so screens can react (23505 = mobile belongs to another). */
export class CustomersError extends Error {
  constructor(
    message: string,
    readonly code: string | null,
    readonly hint: string | null = null,
  ) {
    super(message);
    this.name = "CustomersError";
  }
}

/** One order on the customer's page. */
export interface HistoryOrder {
  id: string;
  job_number: string;
  workspace_name: string;
  branch_name: string;
  stage_name: string | null;
  stage_tag: string | null;
  is_open: boolean;
  is_pending_lead: boolean;
  is_deferred: boolean;
  is_cancelled: boolean;
  is_completed: boolean;
  needs_text: string | null;
  requested_on: string | null;
  created_at: string;
}

export interface HistoryPayment {
  id: string;
  at: string;
  kind: string;
  mode: string;
  amount: number;
  is_pay_later: boolean;
  /** Null for a membership, and for an order this person may not open. */
  job_id: string | null;
  job_number: string | null;
  by: string | null;
}

export interface HistoryRating {
  id: string;
  at: string;
  job_id: string | null;
  job_number: string | null;
  product_stars: number | null;
  driver_stars: number | null;
  service_stars: number | null;
  lowest_stars: number;
  comment: string | null;
}

export interface HistoryChange {
  id: string;
  at: string;
  part: "customer" | "address" | "flag" | "note" | "person" | "photo";
  what: "added" | "changed" | "removed" | "restored" | "merged" | "anonymised";
  /** The columns an edit touched; the values stay out (DL-5914). */
  fields: string[] | null;
  name: string | null;
  by: string | null;
  is_system: boolean;
}

/** Everything that happened with one customer (public.customer_history, DL-5913). */
export interface CustomerHistory {
  created_at: string;
  created_by: string | null;
  orders: { open: number; total: number; rows: HistoryOrder[] };
  payments: { count: number; total: number; rows: HistoryPayment[] };
  /** Null for people the company did not name for ratings. */
  ratings: { count: number; rows: HistoryRating[] } | null;
  changes: { count: number; rows: HistoryChange[] };
}
