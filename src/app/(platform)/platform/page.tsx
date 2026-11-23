import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { formatShortDate } from "@/core/dates";
import { requirePlatform } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { loadAllBalances } from "@/modules/sms/server/data";
import { isLow } from "@/modules/sms/model";

export const metadata: Metadata = {
  title: `${t("platform.tenants.title")} · ${t("shell.product.name")}`,
};

interface TenantRow {
  id: string;
  display_name: string;
  legal_name: string;
  created_at: string;
}

/** Super admin: every tenant, with its organisation ID (DL-020) and staff count. */
export default async function TenantsPage() {
  await requirePlatform();
  const supabase = await userClient();
  const [tenants, orgIds, staff, sms] = await Promise.all([
    supabase
      .from("tenants")
      .select("id, display_name, legal_name, created_at")
      .order("display_name"),
    supabase.rpc("organisation_ids"),
    supabase.from("staff_profiles").select("tenant_id"),
    loadAllBalances(supabase),
  ]);
  const rows = (tenants.data ?? []) as TenantRow[];
  const orgById = new Map(
    ((orgIds.data ?? []) as { tenant_id: string; organisation_id: string }[]).map((o) => [
      o.tenant_id,
      o.organisation_id,
    ]),
  );
  const staffCount = new Map<string, number>();
  for (const s of (staff.data ?? []) as { tenant_id: string }[])
    staffCount.set(s.tenant_id, (staffCount.get(s.tenant_id) ?? 0) + 1);

  return (
    <>
      <header>
        <h1 className="platform-h1">{t("platform.tenants.title")}</h1>
        <a className="platform-back" href="/platform/sms">
          {t("sms.platform.texts")}
        </a>
      </header>
      {tenants.error ? (
        <p role="alert">{t("platform.tenants.loadError")}</p>
      ) : rows.length === 0 ? (
        <p>{t("platform.tenants.empty")}</p>
      ) : (
        <ul className="platform-list" aria-label={t("platform.tenants.title")}>
          {rows.map((r) => (
            <li key={r.id} className="platform-row platform-row--tenant">
              <div>
                <a className="platform-row__title" href={`/platform/tenants/${r.id}`}>
                  {r.display_name}
                </a>
                <div className="platform-row__muted">{r.legal_name}</div>
              </div>
              <div>
                <span className="platform-label">{t("platform.tenants.organisationId")}</span>
                <span className="platform-code">{orgById.get(r.id) ?? "-"}</span>
              </div>
              <div>
                <span className="platform-label">{t("platform.tenants.staff")}</span>
                {staffCount.get(r.id) ?? 0}
              </div>
              <div>
                <span className="platform-label">{t("sms.platform.column")}</span>
                {(() => {
                  const b = sms.get(r.id);
                  if (!b) return "-";
                  return isLow(b.balance, b.lastTopUp) ? (
                    <strong>{t("sms.platform.low", { count: b.balance })}</strong>
                  ) : (
                    b.balance
                  );
                })()}
              </div>
              <div className="platform-row__muted">
                <span className="platform-label">{t("platform.tenants.created")}</span>
                {formatShortDate(new Date(r.created_at))}
              </div>
            </li>
          ))}
        </ul>
      )}
    </>
  );
}
