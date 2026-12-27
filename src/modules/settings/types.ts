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

export type QuickEntryIconName = (typeof quickEntryIcons)[number];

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
  "points_expiring",
  "plan_confirmed",
  "plan_ended",
  "custom",
] as const;
export type TemplateEvent = (typeof templateEvents)[number];

/** Messages about a recurring order (DL-6109): offered only while recurring orders are on. */
export const recurringEvents: readonly string[] = ["plan_confirmed", "plan_ended"];

export interface Branch {
  id: string;
  name: string;
  is_active: boolean;
}

export const completionRules = ["company", "assigned_only", "anyone_allowed"] as const;
export type CompletionRule = (typeof completionRules)[number];

/** Workspace columns only the Owner may change (DL-1905); the database refuses anyone else. */
export const OWNER_ONLY_WORKSPACE_COLUMNS = [
  "payment_collect_stage_id",
  "completion_rule",
  "is_field_payment_allowed",
  "pending_auto_cancel_at",
  "is_advance_hold_dispatch",
  "proof_of_delivery",
  "is_team_allowed",
  "is_lead_worker_used",
  "lead_worker_share_percent",
  "team_split",
] as const;

export const proofRules = ["none", "photo", "photo_or_note"] as const;
export type ProofRule = (typeof proofRules)[number];
export const teamSplits = ["equal", "set_percentages"] as const;
export type TeamSplit = (typeof teamSplits)[number];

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
  /** The stage at which payment is collected; null = at Completed (DL-1901). Owner only. */
  payment_collect_stage_id: string | null;
  /** Who may complete: follow the company, only the assigned field person, or anyone allowed (DL-1902). Owner only. */
  completion_rule: CompletionRule;
  /** Off: payment is taken at the desk only (DL-1903). Owner only. */
  is_field_payment_allowed: boolean;
  /** On: an advance order is not dispatched or started until money is recorded (DL-5340). Owner only. */
  is_advance_hold_dispatch: boolean;
  /** "HH:MM" or "HH:MM:SS"; null = the company's auto-cancel time (DL-1904). Owner only. */
  pending_auto_cancel_at: string | null;
  /** What field staff must add before they complete an order (DL-5920). Owner only. */
  proof_of_delivery: ProofRule;
  /** On: other staff can go along with the assigned person. Owner only. */
  is_team_allowed: boolean;
  /** On: one of the team leads and gets their own share of the incentive (DL-5921). Owner only. */
  is_lead_worker_used: boolean;
  /** The lead worker's percent, 0 to 100; the others share the rest equally. Owner only. */
  lead_worker_share_percent: number;
  /** Without a lead worker: equal parts, or the percentages set on each order. Owner only. */
  team_split: TeamSplit;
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
