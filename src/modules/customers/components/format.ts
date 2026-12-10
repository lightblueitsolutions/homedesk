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
