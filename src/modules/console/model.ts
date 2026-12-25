import { randomInt } from "node:crypto";
import { CONSOLE_PREFIX } from "@/core/auth/console-address";

// Small rules of the Product Admin Console: dates, terms, money, backup codes and addresses.

const DAY_MS = 86_400_000;
const dayOf = (iso: string) => new Date(`${iso}T00:00:00Z`);

/** "2027-01-05" as "5 Jan 2027". A day has no time zone, so nothing moves. */
export function dayText(iso: string | null | undefined): string | null {
  if (!iso) return null;
  return new Intl.DateTimeFormat("en-GB", {
    day: "numeric",
    month: "short",
    year: "numeric",
    timeZone: "UTC",
  }).format(dayOf(iso));
}

/** Whole months when the term ends the day before the same day of a later month, else days. */
export function termLength(from: string, to: string): { months: number } | { days: number } {
  const a = dayOf(from);
  const after = new Date(dayOf(to).getTime() + DAY_MS);
  const months =
    (after.getUTCFullYear() - a.getUTCFullYear()) * 12 + after.getUTCMonth() - a.getUTCMonth();
  return months > 0 && after.getUTCDate() === a.getUTCDate()
    ? { months }
    : { days: Math.round((after.getTime() - a.getTime()) / DAY_MS) };
}

export const daysLeft = (end: string, today: string): number =>
  Math.round((dayOf(end).getTime() - dayOf(today).getTime()) / DAY_MS);

/** An amount as the database keeps it (text, never a rounded number), with its currency. */
export function money(amount: string | null | undefined, currency: string | null): string | null {
  if (!amount) return null;
  const [whole = "0", part] = amount.split(".");
  const grouped = whole.replace(/\B(?=(\d{3})+(?!\d))/g, ",");
  return `${currency ?? ""} ${grouped}${part ? `.${part}` : ""}`.trim();
}

/** Backup codes leave out the look-alikes i, l, o, 0 and 1. */
const CODE_LETTERS = "abcdefghjkmnpqrstuvwxyz23456789";

export function newBackupCodes(): string[] {
  const codes = new Set<string>();
  while (codes.size < 10) {
    const c = Array.from({ length: 10 }, () => CODE_LETTERS[randomInt(CODE_LETTERS.length)]);
    codes.add(`${c.slice(0, 5).join("")}-${c.slice(5).join("")}`);
  }
  return [...codes];
}

/** A typed code without its spaces, dash or capitals. */
export const normaliseCode = (typed: string): string => typed.toLowerCase().replace(/[\s-]/g, "");

function parse(address: string | undefined): URL | null {
  try {
    return new URL(address?.trim() ?? "");
  } catch {
    return null;
  }
}

/** The console's address, from the company site's address. */
export function consoleOrigin(site: string): string {
  const u = new URL(site);
  const host = u.host.replace(/^www\./, "");
  return `${u.protocol}//${host.startsWith(CONSOLE_PREFIX) ? host : `${CONSOLE_PREFIX}${host}`}`;
}

/** The company site's address: the configured one, else this console address without its prefix. */
export function companyOrigin(configured: string | undefined, here: string): string {
  const u = parse(configured) ?? new URL(here);
  return `${u.protocol}//${u.host.replace(CONSOLE_PREFIX, "")}`;
}
