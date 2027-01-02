import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { userClient } from "@/core/auth/supabase";
import { FALLBACK_REGIONAL } from "@/core/regional/bound";
import { getRegionalSettings } from "@/core/regional/server";
import { requireSetting } from "@/modules/settings/server/frame";
import { companyDay, HOLIDAY_DAYS_AHEAD } from "@/modules/branch-hours/model";
import { addCompanyHolidays, removeCompanyHoliday } from "@/modules/branch-hours/server/actions";
import { loadCompanyHolidays } from "@/modules/branch-hours/server/data";
import { CompanyHolidaysScreen } from "@/modules/branch-hours/ui/CompanyHolidaysScreen";

export const metadata: Metadata = {
  title: `${t("branchHours.company.title")} · ${t("shell.product.name")}`,
};

/** Holidays of the whole company: whoever may open Settings sees them, the Owner changes them. */
export default async function CompanyHolidaysPage({
  searchParams,
}: {
  searchParams: Promise<{ year?: string }>;
}) {
  const me = await requireSetting("access.manage_settings", "/settings/holidays");
  const [{ year: asked }, regional, db] = await Promise.all([
    searchParams,
    getRegionalSettings(me.tenantId),
    userClient(),
  ]);
  const { timeZone, dateFormat } = regional ?? FALLBACK_REGIONAL;
  const today = companyDay(timeZone);
  const thisYear = Number(today.slice(0, 4));
  const year = Number(asked);
  const shown =
    Number.isInteger(year) && year >= thisYear - 1 && year <= thisYear + 2 ? year : thisYear;
  const holidays = await loadCompanyHolidays(db, `${thisYear - 2}-01-01`, `${thisYear + 2}-12-31`);
  return (
    <CompanyHolidaysScreen
      holidays={holidays}
      year={shown}
      today={today}
      lastDay={companyDay(timeZone, HOLIDAY_DAYS_AHEAD)}
      dateFormat={dateFormat}
      canEdit={me.isOwner}
      add={addCompanyHolidays}
      remove={removeCompanyHoliday}
    />
  );
}
