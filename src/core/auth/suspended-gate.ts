// The gate's rule for a suspended company (standard 6.1 section 2.6, DL-3360). Pure, so it is
// unit tested; the proxy uses it, and the database still decides with my_suspended_company().

export interface SuspendedSessionFacts {
  status?: string;
  ended_reason?: string | null;
  company_status?: string | null;
  kind?: string;
}

/** The only addresses a suspended company's people may open: the page itself and Sign out. */
const SUSPENDED_ONLY = [/^\/suspended$/, /^\/api\/auth\/sign-out$/];

/** A staff session that ended only because the company's subscription is suspended. */
export function isSuspendedCompanySession(s: SuspendedSessionFacts): boolean {
  return (
    s.status === "ended" &&
    s.ended_reason === "company_paused" &&
    s.company_status === "suspended" &&
    s.kind === "staff"
  );
}

export function suspendedMayOpen(path: string): boolean {
  return SUSPENDED_ONLY.some((r) => r.test(path));
}
