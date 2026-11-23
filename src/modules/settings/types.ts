/** Rows of the settings tables, as the screens see them. Column names match the database. */

export type StageTag =
  | "new"
  | "verification"
  | "ready"
  | "dispatched"
  | "in_progress"
  | "on_hold"
  | "completed"
  | "cancelled";

export const colours = ["blue", "green", "amber", "red", "purple", "teal", "pink", "grey"] as const;
export type Colour = (typeof colours)[number];

export const quickEntryIcons = [
  "zap",
  "phone",
  "truck",
  "package",
  "shopping-bag",
  "house",
  "clipboard-list",
  "calendar",
  "clock",
  "map-pin",
  "user",
  "users",
  "star",
  "bell",
  "wrench",
  "droplet",
  "thermometer",
  "scissors",
  "car",
  "bike",
  "box",
  "gift",
  "credit-card",
  "message-circle",
  "shield",
  "tag",
  "flag",
  "camera",
  "key",
  "mail",
] as const;

export const customFieldTypes = [
  "text",
  "long_text",
  "number",
  "money",
  "date",
  "dropdown",
  "toggle",
  "photo",
] as const;
export type CustomFieldType = (typeof customFieldTypes)[number];

export const templateEvents = [
  "job_received",
  "dispatched_tracking",
  "completed_rating",
  "verification_needed",
  "cancelled",
  "pay_later_reminder",
  "custom",
] as const;
export type TemplateEvent = (typeof templateEvents)[number];

export interface Branch {
  id: string;
  name: string;
  is_active: boolean;
}

export interface Workspace {
  id: string;
  display_name: string;
  workspace_type: "product_delivery" | "service";
  job_number_prefix: string;
  is_verification_required: boolean;
  is_pending_leads_on: boolean;
  is_pending_reminder_on: boolean;
  pending_reminder_minutes: number;
  /** Pending lead sound (DL-175): on/off, which built-in sound, and its volume (10 to 100). */
  is_pending_sound_on: boolean;
  /** Off: orders are paid on delivery (the default). On: paid in advance (DL-850). */
  is_advance_payment_default: boolean;
  pending_sound: string;
  pending_sound_volume: number;
  is_active: boolean;
  sort_order: number;
  /** Read only, from the server: true once the workspace has a job (type and prefix are then fixed, DL-430). */
  has_jobs?: boolean;
}

export interface Stage {
  id: string;
  workspace_id: string;
  name: string;
  tag: StageTag;
  colour: Colour;
  sort_order: number;
  is_hidden: boolean;
}

export interface CustomField {
  id: string;
  workspace_id: string;
  label: string;
  field_type: CustomFieldType;
  options: string[] | null;
  required_before_stage_id: string | null;
  is_visible_to_field: boolean;
  is_active: boolean;
  sort_order: number;
}

export interface QuickEntryButton {
  id: string;
  workspace_id: string;
  label: string;
  colour: Colour;
  icon: (typeof quickEntryIcons)[number];
  pre_filled_note: string | null;
  is_active: boolean;
  sort_order: number;
}

export interface TransportOption {
  id: string;
  name: string;
  needs_driver: boolean;
  is_external: boolean;
  is_active: boolean;
  sort_order: number;
}

export interface Vehicle {
  id: string;
  name: string;
  vehicle_number: string;
  is_active: boolean;
}

export interface ExternalDriver {
  id: string;
  name: string;
  phone: string;
  vehicle_number: string;
  vehicle_type: string | null;
  notes: string | null;
  is_active: boolean;
}

export interface MessageTemplate {
  id: string;
  workspace_id: string;
  name: string;
  when_used: TemplateEvent;
  message_text: string;
  is_active: boolean;
}

/** A toggle-list link: which branches a button, vehicle or driver is available in. */
export interface BranchLink {
  id: string;
  owner_id: string;
  branch_id: string;
  is_enabled: boolean;
}

/** Order uploads of one workspace, for one-off or recurring orders (DL-400). Two rows per workspace. */
export const uploadFileKinds = ["photo", "photo_or_pdf"] as const;
export type UploadFileKind = (typeof uploadFileKinds)[number];
export interface UploadRule {
  id: string;
  workspace_id: string;
  order_kind: "one_off" | "recurring";
  is_on: boolean;
  is_mandatory: boolean;
  file_kind: UploadFileKind;
  /** Null = before Completed. */
  required_before_stage_id: string | null;
  instruction: string | null;
  max_files: number;
  /** Largest file in MB (1 to 5, the platform ceiling). */
  max_file_mb: number;
}
