/**
 * The screens a person may choose as their landing page. This mirrors the database's
 * `landing_pages` list (the database is the one that checks); a unit test keeps the two the same
 * and keeps every address and permission in step with the left menu.
 */
export interface LandingPage {
  key: string;
  portal: "staff" | "field";
  href: string;
  permission?: string;
  /** The switchable module the screen belongs to; off in the plan means it is not offered. */
  module?: string;
  /** Language key for the name shown in the picker. */
  labelKey: string;
}

export const LANDING_PAGES: readonly LandingPage[] = [
  { key: "home", portal: "staff", href: "/", labelKey: "shell.nav.home" },
  {
    key: "jobs-new",
    portal: "staff",
    href: "/jobs/new",
    permission: "jobs.create_first_entry",
    labelKey: "shell.landing.pages.jobsNew",
  },
  {
    key: "jobs-home",
    portal: "staff",
    href: "/jobs",
    permission: "jobs.view_queue",
    labelKey: "shell.landing.pages.jobsHome",
  },
  {
    key: "today-sheet",
    portal: "staff",
    href: "/today/sheet",
    permission: "jobs.view_queue",
    labelKey: "shell.landing.pages.todaySheet",
  },
  {
    key: "appointments",
    portal: "staff",
    href: "/appointments",
    permission: "jobs.view_queue",
    module: "appointments",
    labelKey: "shell.landing.pages.appointments",
  },
  {
    key: "leads-mine",
    portal: "staff",
    href: "/leads",
    permission: "leads.work_own",
    module: "leads",
    labelKey: "shell.landing.pages.leadsMine",
  },
  {
    key: "leads-follow-ups",
    portal: "staff",
    href: "/follow-ups",
    permission: "leads.work_own",
    labelKey: "shell.landing.pages.followUps",
  },
  {
    key: "customers-directory",
    portal: "staff",
    href: "/customers",
    permission: "customers.view",
    labelKey: "shell.landing.pages.customers",
  },
  {
    key: "complaints-list",
    portal: "staff",
    href: "/complaints",
    permission: "jobs.manage_complaints",
    labelKey: "shell.landing.pages.complaints",
  },
  {
    key: "messaging-ratings",
    portal: "staff",
    href: "/ratings",
    permission: "messaging.view_ratings",
    labelKey: "shell.landing.pages.ratings",
  },
  {
    key: "money-receive",
    portal: "staff",
    href: "/money/receive",
    permission: "money.receive_handover",
    labelKey: "shell.landing.pages.moneyReceive",
  },
  {
    key: "money-statement",
    portal: "staff",
    href: "/money/statement",
    permission: "money.receive_handover",
    labelKey: "shell.landing.pages.moneyStatement",
  },
  {
    key: "money-overview",
    portal: "staff",
    href: "/money/cash",
    permission: "money.view_all_cash",
    labelKey: "shell.landing.pages.moneyOverview",
  },
  {
    key: "money-close",
    portal: "staff",
    href: "/money/close",
    permission: "money.close_day",
    labelKey: "shell.landing.pages.moneyClose",
  },
  {
    key: "earnings-mine",
    portal: "staff",
    href: "/earnings/mine",
    permission: "earnings.view_own",
    labelKey: "shell.landing.pages.earningsMine",
  },
  {
    key: "dashboard",
    portal: "staff",
    href: "/dashboard",
    permission: "insights.view_dashboard",
    module: "insights",
    labelKey: "shell.landing.pages.dashboard",
  },
  {
    key: "announcements",
    portal: "staff",
    href: "/announcements",
    labelKey: "shell.landing.pages.announcements",
  },
  { key: "field-home", portal: "field", href: "/field", labelKey: "shell.landing.pages.fieldHome" },
  {
    key: "field-cash",
    portal: "field",
    href: "/field/cash",
    labelKey: "shell.landing.pages.fieldCash",
  },
  {
    key: "field-earnings",
    portal: "field",
    href: "/field/earnings",
    permission: "earnings.view_own",
    labelKey: "shell.landing.pages.fieldEarnings",
  },
  {
    key: "field-announcements",
    portal: "field",
    href: "/field/announcements",
    labelKey: "shell.landing.pages.fieldAnnouncements",
  },
];

/** The default landing address for a portal (what a person without a choice sees today). */
export function defaultLandingHref(portal: "staff" | "field"): string {
  return portal === "field" ? "/field" : "/";
}

/**
 * Where the logo and sign-in take the person: their chosen screen when it is on the list for their
 * portal and their role may open it, otherwise the default. The database checks the same rule.
 */
export function landingHref(
  portal: "staff" | "field",
  key: string | null | undefined,
  mayOpen: (permission: string) => boolean,
): string {
  const page = key ? LANDING_PAGES.find((p) => p.key === key) : undefined;
  if (!page || page.portal !== portal) return defaultLandingHref(portal);
  if (page.permission && !mayOpen(page.permission)) return defaultLandingHref(portal);
  return page.href;
}

/** The pages this person may pick from, for their portal and role. */
export function landingChoices(
  portal: "staff" | "field",
  mayOpen: (permission: string) => boolean,
): LandingPage[] {
  return LANDING_PAGES.filter(
    (p) => p.portal === portal && (!p.permission || mayOpen(p.permission)),
  );
}
