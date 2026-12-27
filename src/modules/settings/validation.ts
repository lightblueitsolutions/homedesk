/**
 * Rules the screens check before saving, so people get a clear message at once. The database
 * enforces every one of these again (the screen is never the only check).
 * Phase 1 sections 5.2 to 5.8.
 */
import { isValidPhone } from "@/core/phone";
import { recurringEvents, type CustomField, type QuickEntryButton, type Stage } from "./types";

export const MAX_WORKSPACES = 10;
export const MAX_CUSTOM_FIELDS = 15;
export const MAX_QUICK_ENTRY_BUTTONS = 3;

/** Placeholders allowed in message templates (Phase 1 section 5.7). */
export const placeholders = [
  "customer name",
  "customer label",
  "job number",
  "workspace",
  "branch trade name",
  "branch phone",
  "tracking link",
  "rating link",
  "google review link",
  "amount due",
  "staff name",
  "driver name",
  "driver phone",
  "vehicle number",
  "date",
  "time",
] as const;
/** A points reminder is about a customer, not about an order: it has its own list (DL-6418). */
export const pointsPlaceholders = [
  "customer name",
  "customer label",
  "workspace",
  "branch trade name",
  "branch phone",
  "points",
  "expiry date",
] as const;

/** Placeholders of a message about a recurring order, which has no order number (DL-6109). */
export const recurringPlaceholders = [
  "customer name",
  "customer label",
  "workspace",
  "branch trade name",
  "branch phone",
  "staff name",
  "how often",
  "next date",
  "end date",
] as const;

/** Returns the first unknown or unclosed placeholder in the text, or null when the text is fine. */
export function badPlaceholder(text: string, whenUsed = ""): string | null {
  const known: readonly string[] = recurringEvents.includes(whenUsed)
    ? recurringPlaceholders
    : whenUsed === "points_expiring"
      ? pointsPlaceholders
      : placeholders;
  for (const m of text.matchAll(/\{([^{}]*)\}/g)) {
    const name = (m[1] ?? "").trim().toLowerCase();
    if (!known.includes(name)) return `{${m[1] ?? ""}}`;
  }
  const stripped = text.replace(/\{[^{}]*\}/g, "");
  if (/[{}]/.test(stripped)) return stripped.includes("{") ? "{" : "}";
  return null;
}

/** "kl 07-ab 1234" and "KL07AB1234" are the same vehicle. */
export function normaliseVehicleNumber(value: string): string {
  return value.trim().replace(/\s+/g, " ").toUpperCase();
}
export function vehicleKey(value: string): string {
  return value.toUpperCase().replace(/[^A-Z0-9]/g, "");
}
export function isVehicleNumber(value: string): boolean {
  return /^[A-Z0-9][A-Z0-9 -]{2,18}[A-Z0-9]$/.test(normaliseVehicleNumber(value));
}

/** A whole +country number (standard 12.4); landlines allowed. */
export const isPhone = (v: string) => isValidPhone(v.trim(), "any");

export function canAddCustomField(fields: CustomField[], workspaceId: string): boolean {
  return (
    fields.filter((f) => f.workspace_id === workspaceId && f.is_active).length < MAX_CUSTOM_FIELDS
  );
}
export function canAddQuickEntry(buttons: QuickEntryButton[], workspaceId: string): boolean {
  return (
    buttons.filter((b) => b.workspace_id === workspaceId && b.is_active).length <
    MAX_QUICK_ENTRY_BUTTONS
  );
}

/** Stages that the system keeps: they cannot be added, hidden, moved or re-tagged by people. */
export const isSystemStage = (s: Pick<Stage, "tag">) =>
  s.tag === "new" || s.tag === "completed" || s.tag === "cancelled" || s.tag === "verification";

/** The stages in flow order, hidden ones last within their place. */
export const sortStages = (stages: Stage[]) =>
  [...stages].sort((a, b) => a.sort_order - b.sort_order || a.name.localeCompare(b.name));

/** The stages a person may re-order: everything between New and Completed except Verification. */
export const movableStages = (stages: Stage[]) =>
  sortStages(stages).filter((s) => !isSystemStage(s));

/** Move one movable stage up or down by one place. Returns the new full order of movable ids. */
export function moveStage(stages: Stage[], id: string, direction: -1 | 1): string[] {
  const ids = movableStages(stages).map((s) => s.id);
  const from = ids.indexOf(id);
  const to = from + direction;
  if (from < 0 || to < 0 || to >= ids.length) return ids;
  const next = [...ids];
  const [moved] = next.splice(from, 1);
  next.splice(to, 0, moved as string);
  return next;
}
