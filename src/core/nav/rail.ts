/**
 * The left menu's layout (Ibrahim, 23 Nov: "organising the side menu bar"). Modules still register
 * their own screens; this decides which plain-language group each one sits in, in what order, and
 * with which icon, so a basic user sees the day's work first and the menu never repeats an icon.
 * Kept in core, not in the modules' registries, so no module's own files change (several are
 * Tier C paths). A screen not listed here keeps its module's group, placed before Reports.
 */
export interface RailGroupLayout {
  id: string;
  labelKey: string;
  /** Item ids in menu order. */
  items: readonly string[];
}

export const RAIL_LAYOUT: readonly RailGroupLayout[] = [
  {
    id: "work",
    labelKey: "shell.nav.groups.work",
    items: [
      "home",
      "jobs-new",
      "jobs-home",
      "today-sheet",
      "recurring-list",
      "appointments",
      "field",
      "field-batches",
      "announcements",
    ],
  },
  {
    id: "leads",
    labelKey: "shell.nav.groups.leads",
    items: ["leads-mine", "leads-follow-ups", "leads-win-back", "leads-all"],
  },
  {
    id: "customers",
    labelKey: "shell.nav.groups.customers",
    items: ["customers-directory", "messaging-ratings", "complaints-list", "customers-import"],
  },
  {
    id: "money",
    labelKey: "shell.nav.groups.money",
    items: [
      "money-receive",
      "money-statement",
      "money-close",
      "money-overview",
      "money-due",
      "money-pay-later",
      "money-matching",
    ],
  },
  {
    id: "earnings",
    labelKey: "shell.nav.groups.earnings",
    items: [
      "earnings-mine",
      "earnings-calculator",
      "earnings-lines",
      "earnings-settle",
      "earnings-promoter-pay",
      "driver-pay-payouts",
      "driver-pay-profiles",
    ],
  },
  {
    id: "reports",
    labelKey: "shell.nav.groups.reports",
    items: [
      "dashboard",
      "reports",
      "scorecards",
      "staff-documents",
      "offline-changes",
      "jobs-recycle-bin",
    ],
  },
];

/** The group every new, unplaced screen goes in front of. */
export const RAIL_LAST_GROUP = "reports";

/**
 * One icon per menu row, never repeated, so a row can be found by its picture. Names are
 * lucide-react icons; the shell draws them (see src/core/shell/rail-icons.tsx).
 */
export const RAIL_ICON: Record<string, string> = {
  home: "House",
  "jobs-new": "SquarePlus",
  "jobs-home": "LayoutList",
  "today-sheet": "ClipboardList",
  "recurring-list": "Repeat",
  appointments: "CalendarDays",
  field: "Truck",
  "field-batches": "Route",
  announcements: "Megaphone",
  "leads-mine": "Contact",
  "leads-follow-ups": "CalendarClock",
  "leads-win-back": "UserRoundSearch",
  "leads-all": "Users",
  "customers-directory": "BookUser",
  "messaging-ratings": "Star",
  "complaints-list": "MessageSquareWarning",
  "customers-import": "Upload",
  "money-receive": "HandCoins",
  "money-statement": "ScrollText",
  "money-close": "CalendarCheck",
  "money-matching": "Scale",
  "money-overview": "Landmark",
  "money-due": "CircleAlert",
  "money-pay-later": "CreditCard",
  "earnings-mine": "Wallet",
  "earnings-calculator": "Calculator",
  "earnings-lines": "ListChecks",
  "earnings-settle": "Banknote",
  "earnings-promoter-pay": "Handshake",
  "driver-pay-payouts": "Coins",
  "driver-pay-profiles": "IdCard",
  dashboard: "ChartColumn",
  reports: "FileChartColumn",
  scorecards: "Medal",
  "staff-documents": "FileBadge",
  "company-activity": "History",
  "offline-changes": "CloudOff",
  "jobs-recycle-bin": "Trash2",
};
