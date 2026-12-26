import type { Who } from "./people";

/**
 * Every route the browser gates visit. A module thread adds its routes here, and the
 * checkbox ban, sideways-scroll and accessibility gates cover them automatically.
 * `kind: "field"` routes are checked at phone widths first (Playbook 6.1); `kind: "both"` (the
 * sign-in screens everyone uses) at every phone and desktop width. `as` is who visits it.
 */
export interface RouteEntry {
  path: string;
  kind: "staff" | "field" | "both";
  as: Who;
}

export const routes: RouteEntry[] = [
  { path: "/", kind: "staff", as: "staff" },
  { path: "/components", kind: "staff", as: "staff" },
  { path: "/me", kind: "staff", as: "staff" },
  { path: "/field", kind: "field", as: "field" },
  { path: "/sign-in", kind: "both", as: "nobody" },
  { path: "/privacy", kind: "both", as: "nobody" },
  { path: "/terms", kind: "both", as: "nobody" },
  { path: "/sign-in?reason=idle", kind: "both", as: "nobody" },
  { path: "/sign-in/email-code", kind: "both", as: "nobody" },
  {
    path: "/link/an-unknown-link-that-does-not-exist-anywhere-at-all-0123",
    kind: "both",
    as: "nobody",
  },
  { path: "/platform/sign-in", kind: "both", as: "nobody" },
  { path: "/platform", kind: "staff", as: "platform" },
  { path: "/platform/tenants/d1000000-0000-4000-8000-000000000000", kind: "staff", as: "platform" },
  // Standard 6.1 §8.5 (DL-3330): the view-only Subscription screen.
  { path: "/settings/subscription", kind: "staff", as: "owner" },
  { path: "/staff-documents", kind: "staff", as: "owner" },
  {
    path: "/staff-documents?staff=d1c00000-0000-4000-8000-000000000006",
    kind: "staff",
    as: "owner",
  },
  { path: "/settings/staff-document-types", kind: "staff", as: "owner" },
  // Standard step 9 (DL-2884): the Owner handover, started for one person, and with nothing waiting.
  {
    path: "/owner-handover?to=d1c00000-0000-4000-8000-000000000006",
    kind: "staff",
    as: "owner",
  },
  { path: "/owner-handover", kind: "staff", as: "staff" },
  { path: "/me/documents", kind: "field", as: "field" },
  { path: "/platform/sms", kind: "staff", as: "platform" },
  { path: "/platform/plans", kind: "staff", as: "platform" },
  { path: "/platform/users", kind: "staff", as: "platform" },
  { path: "/platform/onboard", kind: "staff", as: "platform" },
  { path: "/export", kind: "both", as: "owner" },
  { path: "/platform?status=active&plan=full", kind: "staff", as: "platform" },
  { path: "/platform", kind: "staff", as: "support" },
  { path: "/platform/plans", kind: "staff", as: "support" },
  { path: "/platform/tenants/d1000000-0000-4000-8000-000000000000", kind: "staff", as: "support" },
  { path: "/announcements", kind: "staff", as: "owner" },
  { path: "/announcements", kind: "staff", as: "field" },
  { path: "/field/announcements", kind: "field", as: "field" },
  { path: "/settings/workspaces", kind: "staff", as: "owner" },
  { path: "/settings/ai-assistant", kind: "staff", as: "owner" },
  { path: "/me/ai-assistant", kind: "staff", as: "owner" },
  // The AI connect page needs a signed-in person; with no AI request waiting it shows the
  // "this link has expired" view, which is what the gates check here (standard 6.1 §22.2).
  { path: "/connect-ai/allow", kind: "both", as: "owner" },
  { path: "/settings/stages", kind: "staff", as: "owner" },
  { path: "/settings/custom-fields", kind: "staff", as: "owner" },
  { path: "/settings/quick-entry", kind: "staff", as: "owner" },
  { path: "/settings/transport", kind: "staff", as: "owner" },
  { path: "/settings/vehicles", kind: "staff", as: "staff" },
  { path: "/settings/external-drivers", kind: "staff", as: "staff" },
  { path: "/settings/message-templates", kind: "staff", as: "owner" },
  { path: "/settings/message-templates?type=alerts", kind: "staff", as: "owner" },
  { path: "/customers", kind: "staff", as: "owner" },
  { path: "/customers/d1d00000-0000-4000-8000-000000000001", kind: "staff", as: "owner" },
  { path: "/customers/import", kind: "staff", as: "owner" },
  { path: "/customers/flags", kind: "staff", as: "owner" },
  { path: "/search?q=98111", kind: "staff", as: "owner" },
  { path: "/settings/payment-modes", kind: "staff", as: "staff" },
  { path: "/jobs", kind: "staff", as: "staff" },
  { path: "/jobs/new", kind: "staff", as: "staff" },
  { path: "/jobs/d1e00000-0000-4000-8000-000000000001", kind: "staff", as: "staff" },
  { path: "/jobs/d1e00000-0000-4000-8000-000000000002", kind: "staff", as: "staff" },
  { path: "/jobs/recycle-bin", kind: "staff", as: "staff" },
  { path: "/settings/jobs", kind: "staff", as: "owner" },
  { path: "/money/receive", kind: "staff", as: "staff" },
  { path: "/money/statement", kind: "staff", as: "staff" },
  { path: "/money/cash", kind: "staff", as: "staff" },
  { path: "/money/close", kind: "staff", as: "staff" },
  { path: "/money/due", kind: "staff", as: "staff" },
  { path: "/money/pay-later", kind: "staff", as: "owner" },
  { path: "/money/matching", kind: "staff", as: "owner" },
  { path: "/briefing", kind: "both", as: "owner" },
  { path: "/briefing", kind: "both", as: "staff" },
  {
    path: "/money/matching/00000000-0000-4000-8000-000000000000",
    kind: "staff",
    as: "staff",
  },
  { path: "/money/pay-later/settings", kind: "staff", as: "owner" },
  { path: "/field/cash", kind: "field", as: "field" },
  { path: "/settings/location", kind: "staff", as: "owner" },
  { path: "/jobs/d1e00000-0000-4000-8000-000000000002/dispatch", kind: "staff", as: "staff" },
  { path: "/jobs/d1e00000-0000-4000-8000-000000000002/slip", kind: "staff", as: "staff" },
  { path: "/t/an-unknown-tracking-link-0123456789", kind: "both", as: "nobody" },
  { path: "/", kind: "staff", as: "owner" },
  { path: "/today/sheet", kind: "staff", as: "staff" },
  { path: "/today/sheet?d=2026-01-01", kind: "staff", as: "owner" },
  { path: "/earnings/rules", kind: "staff", as: "owner" },
  { path: "/earnings/lines", kind: "staff", as: "owner" },
  { path: "/earnings/mine", kind: "staff", as: "staff" },
  { path: "/field/earnings", kind: "field", as: "field" },
  { path: "/earnings/calculator", kind: "staff", as: "owner" },
  { path: "/earnings/calculator", kind: "staff", as: "staff" },
  { path: "/field/earnings/calculator", kind: "field", as: "field" },
  { path: "/settings/incentive-calculator", kind: "staff", as: "owner" },
  { path: "/earnings/payment-profiles", kind: "staff", as: "owner" },
  { path: "/earnings/driver-payouts", kind: "staff", as: "owner" },
  { path: "/earnings/promoter-pay", kind: "staff", as: "owner" },
  { path: "/settings/referrals", kind: "staff", as: "owner" },
  { path: "/field/driver-pay", kind: "field", as: "field" },
  { path: "/settings/messages", kind: "staff", as: "owner" },
  { path: "/settings/lead-sound", kind: "staff", as: "owner" },
  { path: "/settings/delay-alerts", kind: "staff", as: "owner" },
  { path: "/settings/uploads", kind: "staff", as: "owner" },
  // Recurring orders (M7, DL-6107): each part of the list, the form, and who may only look.
  { path: "/recurring", kind: "both", as: "owner" },
  { path: "/recurring", kind: "both", as: "staff" },
  { path: "/recurring?tab=calls", kind: "both", as: "staff" },
  { path: "/recurring?tab=declined", kind: "both", as: "staff" },
  { path: "/recurring/new", kind: "both", as: "staff" },
  { path: "/complaints", kind: "staff", as: "owner" },
  { path: "/complaints/new", kind: "staff", as: "owner" },
  { path: "/settings/complaints", kind: "staff", as: "owner" },
  { path: "/ratings", kind: "staff", as: "owner" },
  { path: "/r/an-unknown-rating-link-0123456789", kind: "both", as: "nobody" },
  { path: "/w/an-unknown-wallet-link-0123456789abcdefghijklmno", kind: "both", as: "nobody" },
  { path: "/staff", kind: "staff", as: "owner" },
  { path: "/staff", kind: "staff", as: "staff" },
  { path: "/staff/new", kind: "staff", as: "owner" },
  { path: "/staff/d1c00000-0000-4000-8000-000000000006", kind: "staff", as: "owner" },
  { path: "/staff/d1c00000-0000-4000-8000-000000000006", kind: "staff", as: "staff" },
  { path: "/staff/roles", kind: "staff", as: "owner" },
  { path: "/staff/roles/d1e00000-0000-4000-8000-000000000001", kind: "staff", as: "owner" },
  { path: "/branches", kind: "staff", as: "owner" },
  { path: "/branches/new", kind: "staff", as: "owner" },
  { path: "/branches/d1b00000-0000-4000-8000-000000000001", kind: "staff", as: "owner" },
  { path: "/branches/d1b00000-0000-4000-8000-000000000001", kind: "staff", as: "staff" },
  { path: "/settings/company", kind: "staff", as: "owner" },
  { path: "/settings/sms", kind: "staff", as: "owner" },
  { path: "/settings/loyalty", kind: "staff", as: "owner" },
  { path: "/settings/vouchers", kind: "staff", as: "owner" },
  { path: "/settings/memberships", kind: "staff", as: "owner" },
  { path: "/settings/retention", kind: "staff", as: "owner" },
  { path: "/settings/sign-in", kind: "staff", as: "owner" },
  { path: "/activity", kind: "staff", as: "owner" },
  {
    path: "/activity?module=access&branch=d1b00000-0000-4000-8000-000000000001",
    kind: "staff",
    as: "owner",
  },
  { path: "/staff/d1c00000-0000-4000-8000-000000000006/activity", kind: "staff", as: "owner" },
  { path: "/settings/notifications", kind: "staff", as: "owner" },
  { path: "/activity", kind: "staff", as: "staff" },
  { path: "/dashboard", kind: "staff", as: "owner" },
  { path: "/dashboard?d=2026-01-01", kind: "staff", as: "owner" },
  { path: "/dashboard?b=d1b00000-0000-4000-8000-000000000001", kind: "staff", as: "owner" },
  { path: "/dashboard?from=2026-01-01&to=2026-12-31", kind: "staff", as: "owner" },
  { path: "/dashboard", kind: "staff", as: "staff" },
  { path: "/settings/dashboard", kind: "staff", as: "owner" },
  // The one Reports page (M5, DL-5802): the list, a report of each shape, one customer, the files, own reports.
  { path: "/reports", kind: "staff", as: "owner" },
  { path: "/reports", kind: "staff", as: "staff" },
  { path: "/reports/jobs_by_stage", kind: "staff", as: "owner" },
  { path: "/reports/collections", kind: "staff", as: "staff" },
  { path: "/reports/job_sheet", kind: "staff", as: "owner" },
  { path: "/reports/busiest_hours", kind: "staff", as: "owner" },
  { path: "/reports/customer_360", kind: "staff", as: "owner" },
  {
    path: "/reports/customer_360?c=d1d00000-0000-4000-8000-000000000001",
    kind: "staff",
    as: "owner",
  },
  { path: "/reports/files", kind: "staff", as: "owner" },
  { path: "/reports/month_statement", kind: "staff", as: "owner" },
  { path: "/reports/month_statement", kind: "staff", as: "staff" },
  { path: "/reports/own/new", kind: "staff", as: "owner" },
  { path: "/reports/points", kind: "staff", as: "owner" },
  { path: "/reports/vouchers", kind: "staff", as: "owner" },
  { path: "/reports/campaigns", kind: "staff", as: "owner" },
  { path: "/reports/points", kind: "staff", as: "staff" },
  { path: "/leads", kind: "staff", as: "staff" },
  { path: "/leads/new", kind: "staff", as: "staff" },
  { path: "/leads/all", kind: "staff", as: "owner" },
  { path: "/leads/import", kind: "staff", as: "owner" },
  { path: "/follow-ups", kind: "staff", as: "staff" },
  { path: "/follow-ups", kind: "staff", as: "owner" },
  // Customer location by link (DL-1200 to DL-1214).
  { path: "/settings/location-link", kind: "staff", as: "owner" },
  {
    path: "/l/an-unknown-location-link-that-does-not-exist-0123456789",
    kind: "both",
    as: "nobody",
  },
];

const range = (from: number, to: number, step: number) =>
  Array.from({ length: Math.floor((to - from) / step) + 1 }, (_, i) => from + i * step);

/** Playbook 6.1, plus the Windows laptop widths and 360 Ibrahim asked for. */
export const staffWidths = [
  ...new Set([360, 390, 768, ...range(1024, 2560, 64), 1280, 1366, 1440, 1536, 1920]),
].sort((a, b) => a - b);
export const fieldWidths = [320, 360, 375, 390, 412, 430, 768];

export function widthsFor(route: RouteEntry): number[] {
  if (route.kind === "field") return fieldWidths;
  if (route.kind === "staff") return staffWidths;
  return [...new Set([...fieldWidths, ...staffWidths])].sort((a, b) => a - b);
}
