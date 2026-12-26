/**
 * Sign-out rules (standard 6.1 §5.5, DL-3140): automatic sign-out after 1 hour to 30 days of no
 * use, shown as hours or days, and an optional fixed daily time. Pure helpers shared by the
 * Sign-in Rules screen and its tests; the database checks the same limits again.
 */
export const IDLE_MIN_MINUTES = 60;
export const IDLE_MAX_MINUTES = 30 * 24 * 60;

export type IdleUnit = "hours" | "days";

/** How a stored number of minutes is shown: whole days when it is, otherwise hours. */
export function idleToParts(minutes: number): { amount: string; unit: IdleUnit } {
  if (minutes >= 1440 && minutes % 1440 === 0)
    return { amount: String(minutes / 1440), unit: "days" };
  const hours = minutes / 60;
  return {
    amount: Number.isInteger(hours) ? String(hours) : String(Math.round(hours * 100) / 100),
    unit: "hours",
  };
}

/** The minutes for what was typed, or null when it is not a whole number in range. */
export function partsToIdle(amount: string, unit: IdleUnit): number | null {
  const text = amount.trim();
  if (!/^\d{1,4}$/.test(text)) return null;
  const minutes = Number(text) * (unit === "days" ? 1440 : 60);
  return minutes >= IDLE_MIN_MINUTES && minutes <= IDLE_MAX_MINUTES ? minutes : null;
}

/** "HH:MM" (24-hour) or null. */
export function cleanDailyTime(value: string): string | null {
  const m = /^(\d{2}):(\d{2})$/.exec(value.trim());
  if (!m) return null;
  return Number(m[1]) < 24 && Number(m[2]) < 60 ? `${m[1]}:${m[2]}` : null;
}
