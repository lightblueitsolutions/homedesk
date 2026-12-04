/**
 * Pages whose buttons stay in the page and never move into the top bar (DL-2012).
 *
 * These screens belong to the protected areas (sign-in and permissions, money, incentives,
 * loyalty), so their layout changes only with a review card (PR 117 review M2). Moving their
 * buttons up can come with the card for that area.
 */
export const KEEP_ACTIONS_IN_PAGE = [
  "/staff",
  "/branches",
  "/me",
  "/money",
  "/earnings",
  "/settings/company",
  "/settings/loyalty",
  "/settings/memberships",
  "/settings/referrals",
  "/settings/vouchers",
] as const;

/** Whether the open page's buttons may move into the top bar on a wide screen. */
export function mayLiftPageActions(pathname: string | null): boolean {
  if (!pathname) return false;
  return !KEEP_ACTIONS_IN_PAGE.some((p) => pathname === p || pathname.startsWith(`${p}/`));
}
