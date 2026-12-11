import { formatShortDate } from "@/core/dates";
import { t } from "@/core/i18n";
import { CustomersError } from "../types";

/** "22 Nov 2026, 04:12 PM" in the tenant's time zone. */
export function formatDateTime(iso: string | null | undefined, timeZone?: string): string {
  if (!iso) return "";
  const d = new Date(iso);
  const time = new Intl.DateTimeFormat("en-US", {
    timeZone: timeZone ?? "Asia/Kolkata",
    hour: "2-digit",
    minute: "2-digit",
    hour12: true,
  }).format(d);
  return `${formatShortDate(d, timeZone)}, ${time}`;
}

export function formatDate(iso: string | null | undefined, timeZone?: string): string {
  return iso ? formatShortDate(new Date(iso), timeZone) : "";
}

/** A plain-language message for a failed action. */
export function errorText(e: unknown): string {
  if (e instanceof CustomersError) {
    if (e.code === "42501") return t("customers.errors.notAllowed");
    if (e.code === "P0002") return t("customers.errors.notFound");
    return e.message;
  }
  return t("customers.errors.generic");
}

/** Import problems come as language keys from the screen's own checks, or as sentences from the server. */
export function importMessage(message: string): string {
  const [key, extra] = message.split(":");
  const known = [
    "invalidMobile",
    "missingName",
    "addressNeedsPin",
    "pinNotUsed",
    "pinNeedsAddress",
    "duplicateInFile",
    "unknownFlag",
  ];
  if (key && known.includes(key))
    return t(`customers.import.problems.${key}`, { flag: extra ?? "" });
  return message;
}

function dayKey(d: Date, timeZone: string): number {
  const parts = new Intl.DateTimeFormat("en-CA", {
    timeZone,
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).formatToParts(d);
  const get = (type: string) => Number(parts.find((p) => p.type === type)?.value ?? 0);
  return Date.UTC(get("year"), get("month") - 1, get("day")) / 86400000;
}

/**
 * The directory's "Last order" in the prototype's words: Today, Yesterday, "3 days ago" up to six
 * days, then the date. Counted in calendar days of the company's time zone (DL-2204).
 */
export function formatLastOrder(
  iso: string | null | undefined,
  now: Date = new Date(),
  timeZone = "Asia/Kolkata",
): string {
  if (!iso) return t("customers.list.never");
  const d = new Date(iso);
  const days = dayKey(now, timeZone) - dayKey(d, timeZone);
  if (days <= 0) return t("customers.list.today");
  if (days === 1) return t("customers.list.yesterday");
  if (days < 7) return t("customers.list.daysAgo", { n: days });
  return formatShortDate(d, timeZone);
}

/** Two letters for the initials circle ("Meera Krishnan" -> "MK"). */
export function initials(name: string): string {
  return name
    .trim()
    .split(/\s+/)
    .filter(Boolean)
    .slice(0, 2)
    .map((p) => p[0]!.toUpperCase())
    .join("");
}
