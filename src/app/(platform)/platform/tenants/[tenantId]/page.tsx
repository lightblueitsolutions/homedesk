import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { t } from "@/core/i18n";
import { formatClockTime, formatShortDate } from "@/core/dates";
import { requirePlatform } from "@/core/auth/access";
import { isUuid } from "@/core/auth/route";
import { userClient } from "@/core/auth/supabase";
import {
  TenantSettingsForm,
  type TenantSettingsValues,
} from "@/modules/access/ui/TenantSettingsForm";
import { StaffAccessActions } from "@/modules/access/ui/StaffAccessActions";
import { loadCredits } from "@/modules/sms/server/data";
import { correctCredits, topUpCredits } from "@/modules/sms/server/platform-actions";
import { CreditsPanel } from "@/modules/sms/ui/CreditsPanel";

export const metadata: Metadata = {
  title: `${t("platform.tenants.title")} · ${t("shell.product.name")}`,
};

interface StaffRow {
  id: string;
  full_name: string;
  username: string;
  status: "active" | "locked" | "disabled";
  mobile: string;
  role_id: string;
}
interface Overview {
  staff_id: string;
  has_sign_in: boolean;
  live_sessions: number;
  last_signed_in_at: string | null;
  link_expires_at: string | null;
}

/** Super admin: one tenant's settings and every staff member's sign-in, with the account actions. */
export default async function TenantPage({ params }: { params: Promise<{ tenantId: string }> }) {
  await requirePlatform();
  const { tenantId } = await params;
  if (!isUuid(tenantId)) notFound();
  const supabase = await userClient();

  const [tenant, settings, orgIds, staff, roles, overview, smsCredits] = await Promise.all([
    supabase
      .from("tenants")
      .select("id, display_name, legal_name")
      .eq("id", tenantId)
      .maybeSingle(),
    supabase
      .from("tenant_settings")
      .select(
        "currency_code, time_zone, phone_country_code, sign_in_method, idle_sign_out_minutes, is_own_password_change_allowed",
      )
      .eq("tenant_id", tenantId)
      .maybeSingle(),
    supabase.rpc("organisation_ids"),
    supabase
      .from("staff_profiles")
      .select("id, full_name, username, status, mobile, role_id")
      .eq("tenant_id", tenantId)
      .order("full_name"),
    supabase.from("roles").select("id, name").eq("tenant_id", tenantId),
    supabase.rpc("access_sign_in_overview", { p_tenant_id: tenantId }),
    loadCredits(supabase, tenantId),
  ]);
  if (!tenant.data || !settings.data) notFound();

  const orgId = ((orgIds.data ?? []) as { tenant_id: string; organisation_id: string }[]).find(
    (o) => o.tenant_id === tenantId,
  )?.organisation_id;
  const roleName = new Map(
    ((roles.data ?? []) as { id: string; name: string }[]).map((r) => [r.id, r.name]),
  );
  const facts = new Map(((overview.data ?? []) as Overview[]).map((o) => [o.staff_id, o]));
  const s = settings.data as Omit<TenantSettingsValues, "display_name" | "legal_name">;
  const values: TenantSettingsValues = {
    ...s,
    display_name: tenant.data.display_name,
    legal_name: tenant.data.legal_name,
  };
  const tz = s.time_zone;
  const when = (iso: string | null) =>
    iso ? `${formatShortDate(new Date(iso), tz)}, ${formatClockTime(new Date(iso), tz)}` : "-";

  return (
    <>
      <header>
        <a className="platform-back" href="/platform">
          {t("platform.tenant.back")}
        </a>
        <h1 className="platform-h1">{tenant.data.display_name}</h1>
        <dl className="platform-facts">
          <div>
            <dt>{t("platform.tenants.organisationId")}</dt>
            <dd className="platform-code">{orgId ?? "-"}</dd>
          </div>
          <div>
            <dt>{t("platform.tenants.staff")}</dt>
            <dd>{(staff.data ?? []).length}</dd>
          </div>
        </dl>
      </header>

      <section aria-labelledby="settings-h">
        <h2 id="settings-h" className="platform-h2">
          {t("platform.tenant.settingsTitle")}
        </h2>
        <TenantSettingsForm tenantId={tenantId} initial={values} />
      </section>

      <section aria-labelledby="sms-h">
        <h2 id="sms-h" className="platform-h2">
          {t("sms.platform.section")}
        </h2>
        <CreditsPanel
          tenantId={tenantId}
          initial={smsCredits}
          timeZone={tz}
          topUp={topUpCredits}
          correct={correctCredits}
        />
      </section>

      <section aria-labelledby="staff-h">
        <h2 id="staff-h" className="platform-h2">
          {t("platform.tenant.staffTitle")}
        </h2>
        <p className="platform-row__muted">{t("platform.tenant.ownerNote")}</p>
        <ul className="platform-list" aria-labelledby="staff-h">
          {((staff.data ?? []) as StaffRow[]).map((p) => {
            const f = facts.get(p.id);
            return (
              <li key={p.id} className="platform-row platform-row--staff">
                <div>
                  <div className="platform-row__title">{p.full_name}</div>
                  <div className="platform-row__muted">{p.username}</div>
                </div>
                <div>
                  <span className="platform-label">{t("platform.tenant.colRole")}</span>
                  {roleName.get(p.role_id) ?? "-"}
                </div>
                <div>
                  <span className="platform-label">{t("platform.tenant.colStatus")}</span>
                  {t(
                    `access.status.${p.status !== "active" || f?.has_sign_in ? p.status : "noSignIn"}`,
                  )}
                </div>
                <div className="platform-row__muted">
                  <span className="platform-label">{t("platform.tenant.colSessions")}</span>
                  {t("platform.tenant.devices", { count: f?.live_sessions ?? 0 })}
                  <div>
                    {t("platform.tenant.lastSignIn", { time: when(f?.last_signed_in_at ?? null) })}
                  </div>
                </div>
                <div>
                  <StaffAccessActions
                    staff={{
                      id: p.id,
                      fullName: p.full_name,
                      status: p.status,
                      hasSignIn: Boolean(f?.has_sign_in),
                      mobile: p.mobile,
                    }}
                    allowed={["unblock", "disable", "reenable", "sign-out-everywhere", "link"]}
                    phoneCountryCode={s.phone_country_code}
                  />
                </div>
              </li>
            );
          })}
        </ul>
      </section>
    </>
  );
}
