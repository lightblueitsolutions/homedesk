// Payment modes: the rules the screen shows and the server checks before the database checks them
// again (Phase 1 section 5.5). The database is the final word; these keep messages friendly.

export const BUILT_IN_KEYS = [
  "cash",
  "upi",
  "card",
  "loyalty_points",
  "pay_later",
  "prepaid_balance",
] as const;
export type BuiltInKey = (typeof BUILT_IN_KEYS)[number];

export const NAME_MAX = 40;
export const REASON_MIN = 3;
export const REASON_MAX = 500;

export interface PaymentMode {
  id: string;
  name: string;
  baseKey: BuiltInKey | null;
  isBuiltIn: boolean;
  isCashLike: boolean;
  isActive: boolean;
  /** Built-in mode that arrives in a later phase: shown, never switchable on. */
  isLocked: boolean;
  /** A payment has used this mode: it can never be deleted and its cash-like flag is fixed. */
  isUsed: boolean;
  sortOrder: number;
}

/** A row of public.payment_modes as the database returns it. */
export interface PaymentModeRow {
  id: string;
  name: string;
  base_key: string | null;
  is_built_in: boolean;
  is_cash_like: boolean;
  is_active: boolean;
  is_locked: boolean;
  first_used_at: string | null;
  sort_order: number;
}

export const PAYMENT_MODE_COLUMNS =
  "id, name, base_key, is_built_in, is_cash_like, is_active, is_locked, first_used_at, sort_order";

export function fromRow(row: PaymentModeRow): PaymentMode {
  const baseKey = (BUILT_IN_KEYS as readonly string[]).includes(row.base_key ?? "")
    ? (row.base_key as BuiltInKey)
    : null;
  return {
    id: row.id,
    name: row.name,
    baseKey,
    isBuiltIn: row.is_built_in,
    isCashLike: row.is_cash_like,
    isActive: row.is_active,
    isLocked: row.is_locked,
    isUsed: row.first_used_at !== null,
    sortOrder: row.sort_order,
  };
}

export const canSwitchOn = (m: PaymentMode) => !m.isLocked;
/** Pay Later follows the company's Pay Later switch (Phase 2 DL-700), never this screen. */
export const isPayLaterMode = (m: PaymentMode) => m.baseKey === "pay_later";
/** Loyalty Points follows the loyalty switch in Settings, Loyalty points (Phase 3, DL-927). */
export const isLoyaltyMode = (m: PaymentMode) => m.baseKey === "loyalty_points";
export const canRename = (m: PaymentMode) => !m.isBuiltIn;
export const canChangeCashLike = (m: PaymentMode) => !m.isBuiltIn && !m.isUsed;
export const canDelete = (m: PaymentMode) => !m.isBuiltIn && !m.isUsed;

export const normaliseName = (name: string) => name.trim().replace(/\s+/g, " ");

export type NameError = "nameRequired" | "nameTooLong" | "nameTaken";

/** Checks a new or changed name against the tenant's other modes (case and spaces ignored). */
export function nameError(name: string, modes: PaymentMode[], exceptId?: string): NameError | null {
  const clean = normaliseName(name);
  if (!clean) return "nameRequired";
  if (clean.length > NAME_MAX) return "nameTooLong";
  const key = clean.toLowerCase();
  if (modes.some((m) => m.id !== exceptId && normaliseName(m.name).toLowerCase() === key)) {
    return "nameTaken";
  }
  return null;
}

export function sortModes(modes: PaymentMode[]): PaymentMode[] {
  return [...modes].sort((a, b) => a.sortOrder - b.sortOrder || a.name.localeCompare(b.name));
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
export const isUuid = (v: unknown): v is string => typeof v === "string" && UUID.test(v);
