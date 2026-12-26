// Working out calendar days and moments in a company's time zone (DL-5410). Nothing here is printed
// for a person: what people read comes from useFormats() or getFormats(). Framework-free.

/** The calendar day at a moment in a time zone, as "2026-11-24". */
export function dayIn(timeZone: string, at: Date | number = new Date()): string {
  return new Intl.DateTimeFormat("en-CA", {
    timeZone,
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
  }).format(at);
}

/** The day `days` after a calendar day (before it when negative). */
export function shiftDay(day: string, days: number): string {
  const d = new Date(`${day}T12:00:00Z`);
  d.setUTCDate(d.getUTCDate() + days);
  return d.toISOString().slice(0, 10);
}

function wallClock(ms: number, timeZone: string): (type: Intl.DateTimeFormatPartTypes) => number {
  const parts = new Intl.DateTimeFormat("en-US", {
    timeZone,
    hourCycle: "h23",
    year: "numeric",
    month: "2-digit",
    day: "2-digit",
    hour: "2-digit",
    minute: "2-digit",
    second: "2-digit",
  }).formatToParts(new Date(ms));
  return (type) => Number(parts.find((p) => p.type === type)?.value ?? 0);
}

/** How far a time zone is ahead of UTC at a moment, in milliseconds. */
function offsetAt(ms: number, timeZone: string): number {
  const get = wallClock(ms, timeZone);
  return (
    Date.UTC(get("year"), get("month") - 1, get("day"), get("hour"), get("minute"), get("second")) -
    ms
  );
}

/** The moment a clock in the time zone shows this time ("2026-11-24T10:30"); null when not a time. */
export function zonedToIso(local: string, timeZone: string): string | null {
  const m = /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})$/.exec(local.trim());
  if (!m) return null;
  const [y, mo, d, h, mi] = m.slice(1).map(Number) as [number, number, number, number, number];
  const asUtc = Date.UTC(y, mo - 1, d, h, mi);
  if (Number.isNaN(asUtc)) return null;
  // Twice, so a day whose offset differs from the day before still lands on the right moment.
  const guess = asUtc - offsetAt(asUtc, timeZone);
  const exact = asUtc - offsetAt(guess, timeZone);
  if (Number.isNaN(exact)) return null;
  const iso = new Date(exact).toISOString();
  // A time the clocks skip that day (2:30 on a spring morning) is the moment just after the skip.
  return isoToZoned(iso, timeZone) === local.trim()
    ? iso
    : new Date(Math.max(guess, exact)).toISOString();
}

/** A moment as a date-and-time box holds it ("2026-11-24T10:30"), in the time zone. */
export function isoToZoned(iso: string, timeZone: string): string {
  const get = wallClock(new Date(iso).getTime(), timeZone);
  const two = (type: Intl.DateTimeFormatPartTypes) => String(get(type)).padStart(2, "0");
  return `${get("year")}-${two("month")}-${two("day")}T${two("hour")}:${two("minute")}`;
}

/** The moment a calendar day starts in a time zone ("2026-11-23", "Asia/Kolkata" is 18:30 UTC). */
export function zonedDayStart(day: string, timeZone: string): Date {
  return new Date(zonedToIso(`${day}T00:00`, timeZone) ?? Number.NaN);
}
