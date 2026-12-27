import Link from "next/link";
import { t } from "@/core/i18n";
import type { TwoFactorNotice } from "@/core/auth/access";

/**
 * On every page during the grace period of a role that becomes Mandatory (standard 8.1 §5.7,
 * DL-5943), for a person who has not set up two-step sign-in. They can keep working. `when` is the
 * end of the grace period in the company's own time zone and format.
 */
export function TwoFactorBanner({
  notice,
  when,
}: {
  notice: TwoFactorNotice | null;
  when: string;
}) {
  if (!notice) return null;
  return (
    <div className="app-company-banner app-company-banner--action" role="status">
      <span>{t(`shell.twoFactor.${notice.setUp ? "setUpBy" : "emailFrom"}`, { when })}</span>
      {notice.setUp ? (
        <Link className="app-company-banner__go" href="/me#two-step">
          {t("shell.twoFactor.setUpNow")}
        </Link>
      ) : null}
    </div>
  );
}
