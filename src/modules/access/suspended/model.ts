import { formatDate, type DateFormat } from "@/core/regional/formats";

/** What the "Subscription suspended" page shows (standard 6.1 section 2.6, DL-3360). */
export interface SuspendedPage {
  company: string;
  isSuperAdmin: boolean;
  /** Formatted in the company's time zone and date format; null when unknown. */
  suspendedOn: string | null;
  keptUntil: string | null;
  /** Super Admin only. */
  planName: string | null;
  billingCycle: "monthly" | "yearly" | null;
  paidUntil: string | null;
}

const str = (v: unknown): string | null => (typeof v === "string" && v !== "" ? v : null);

/** Reads the database's answer; null when the person has no suspended page. Pure, so it is tested. */
export function parseSuspendedPage(data: unknown): SuspendedPage | null {
  if (!data || typeof data !== "object") return null;
  const d = data as Record<string, unknown>;
  const company = str(d.company);
  if (!company) return null;
  const rs = {
    timeZone: str(d.time_zone) ?? "UTC",
    dateFormat: (str(d.date_format) ?? "D MMM YYYY") as DateFormat,
  };
  const when = (v: unknown): string | null => {
    const s = str(v);
    if (!s) return null;
    const date = new Date(s);
    return Number.isNaN(date.getTime()) ? null : formatDate(date, rs);
  };
  // "Paid until" is a calendar date, not a moment: shown as it is, never moved by a time zone.
  const day = (v: unknown): string | null => {
    const s = str(v);
    if (!s || !/^\d{4}-\d{2}-\d{2}$/.test(s)) return null;
    return formatDate(new Date(`${s}T12:00:00Z`), { ...rs, timeZone: "UTC" });
  };
  const cycle =
    d.billing_cycle === "monthly" || d.billing_cycle === "yearly" ? d.billing_cycle : null;
  const isSuperAdmin = d.is_super_admin === true;
  return {
    company,
    isSuperAdmin,
    suspendedOn: when(d.suspended_at),
    keptUntil: when(d.kept_until),
    planName: isSuperAdmin ? str(d.plan_name) : null,
    billingCycle: isSuperAdmin ? cycle : null,
    paidUntil: isSuperAdmin ? day(d.paid_until) : null,
  };
}
