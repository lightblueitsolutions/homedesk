import { t } from "@/core/i18n";
import { formatPhone } from "@/core/phone";
import type { SuperAdmin } from "../../server/admin-data";
import "./admin.css";

/**
 * The company's Super Admins on the company profile, read only (standard 2.3, DL-5866): their own
 * details change on their own page. Empty for a person who may not see all staff.
 */
export function SuperAdminsPanel({ people }: { people: SuperAdmin[] }) {
  if (!people.length) return null;
  return (
    <section className="adm-panel">
      <h2 className="adm-panel__title" id="super-admins-title">
        {t("access.admin.company.superAdmins")}
      </h2>
      <p className="adm-muted">{t("access.admin.company.superAdminsHint")}</p>
      <ul className="adm-list" aria-labelledby="super-admins-title">
        {people.map((p) => (
          <li key={p.id} className="adm-row adm-row--staff">
            <div className="adm-row__title">{p.name}</div>
            <div>
              <span className="adm-label adm-label--always">
                {t("access.admin.company.superAdminEmail")}
              </span>
              {p.email ?? t("access.admin.company.superAdminNone")}
            </div>
            <div>
              <span className="adm-label adm-label--always">
                {t("access.admin.company.superAdminPhone")}
              </span>
              {formatPhone(p.phone)}
            </div>
          </li>
        ))}
      </ul>
    </section>
  );
}
