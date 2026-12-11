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
import {
  loadPayments,
  loadPlans,
  loadSmsPrice,
  loadStatusHistory,
  loadSubscription,
  loadTenantData,
  loadTenantModules,
} from "@/modules/platform/server/data";
import {
  HistoryCard,
  ModulesCard,
  PaymentsCard,
  SmsPriceCard,
  SubscriptionCard,
  TenantDataCard,
} from "@/modules/platform/ui/TenantSections";
import { TenantControls } from "@/modules/platform/ui/TenantControls";
import { formatMoney } from "@/modules/money/model";

export const metadata: Metadata = {
  title: `${t("platform.tenants.title")} · ${t("shell.product.name")}`,
};

interface StaffRow {
  id: string;
  full_name: string;
  username: string;
  status: "active" | "locked" | "suspended" | "disabled";
  force_password_reset: boolean;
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

/**
 * One tenant (Phase 4 section 3.2): subscription, modules, payments, state history, SMS credits and
 * price, the tenant's own data (read only), settings and every staff member's sign-in. The Super
 * admin also gets the settings form and the account actions; Support sees the same page read only.
 */
export default async function TenantPage({ params }: { params: Promise<{ tenantId: string }> }) {
  const me = await requirePlatform();
  const superAdmin = me.platformRole === "super_admin";
  const { tenantId } = await params;
  if (!isUuid(tenantId)) notFound();
  const supabase = await userClient();

  const [sub, modules, payments, history, smsPrice, tenantData, plans] = await Promise.all([
    loadSubscription(supabase, tenantId),
    loadTenantModules(supabase, tenantId),
    loadPayments(supabase, tenantId),
    loadStatusHistory(supabase, tenantId),
    loadSmsPrice(supabase, tenantId),
    loadTenantData(supabase, tenantId),
    loadPlans(supabase),
  ]);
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
      .select("id, full_name, username, status, mobile, role_id, force_password_reset")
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
  // Billing money is in the company's plan currency (all plans use INR for now).
  const billingCurrency =
    plans.find((p) => p.planKey === sub?.planKey)?.currencyCode ?? plans[0]?.currencyCode ?? "INR";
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

      {superAdmin ? null : (
        <p className="pc-note" role="note">
          {t("platform.tenant.supportNote")}
        </p>
      )}

      <div className="pc-grid">
        <SubscriptionCard sub={sub} timeZone={tz} />
        <ModulesCard modules={modules} />
        <PaymentsCard payments={payments} currency={billingCurrency} />
        <HistoryCard history={history} timeZone={tz} />
        <SmsPriceCard price={smsPrice} currency={billingCurrency} />
        <TenantDataCard data={tenantData} timeZone={tz} />
      </div>

      {superAdmin && sub ? (
        <section aria-labelledby="controls-h">
          <h2 id="controls-h" className="platform-h2">
            {t("platform.controls.title")}
          </h2>
          <TenantControls
            tenantId={tenantId}
            tenantName={tenant.data.display_name}
            planKey={sub.planKey}
            billingCycle={sub.billingCycle}
            allowedBranches={sub.allowedBranches}
            paidUntil={sub.paidUntil}
            status={sub.status}
            hasAppointmentsAddon={sub.hasAppointmentsAddon}
            removalScheduledAt={sub.removalScheduledAt}
            plans={plans.map((p) => ({ planKey: p.planKey, name: p.name, isActive: p.isActive }))}
            modules={modules}
            payments={payments
              .filter(
                (p) => p.kind === "payment" && !payments.some((r) => r.reversesPaymentId === p.id),
              )
              .map((p) => ({
                id: p.id,
                label: `${formatMoney(p.signedAmount, billingCurrency)} · ${p.paidOn} · ${p.method}`,
                reversible: true,
              }))}
          />
        </section>
      ) : null}

      <section aria-labelledby="settings-h">
        <h2 id="settings-h" className="platform-h2">
          {t("platform.tenant.settingsTitle")}
        </h2>
        {superAdmin ? (
          <TenantSettingsForm tenantId={tenantId} initial={values} />
        ) : (
          <dl className="pc-dl pc-card">
            <dt>{t("platform.tenant.displayName")}</dt>
            <dd>{values.display_name}</dd>
            <dt>{t("platform.tenant.legalName")}</dt>
            <dd>{values.legal_name}</dd>
            <dt>{t("platform.tenant.currency")}</dt>
            <dd>{values.currency_code}</dd>
            <dt>{t("platform.tenant.timeZone")}</dt>
            <dd>{values.time_zone}</dd>
            <dt>{t("platform.tenant.phoneCode")}</dt>
            <dd>{values.phone_country_code}</dd>
            <dt>{t("platform.tenant.signInMethod")}</dt>
            <dd>{t(`platform.tenant.methods.${values.sign_in_method}`)}</dd>
            <dt>{t("platform.tenant.idleMinutes")}</dt>
            <dd>{values.idle_sign_out_minutes}</dd>
            <dt>{t("platform.tenant.ownPassword")}</dt>
            <dd>
              {values.is_own_password_change_allowed ? t("core.toggle.on") : t("core.toggle.off")}
            </dd>
          </dl>
        )}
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
          readOnly={!superAdmin}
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
                  {superAdmin ? (
                    <StaffAccessActions
                      staff={{
                        id: p.id,
                        fullName: p.full_name,
                        status: p.status,
                        hasSignIn: Boolean(f?.has_sign_in),
                        passwordAsked: p.force_password_reset,
                        mobile: p.mobile,
                      }}
                      allowed={[
                        "unblock",
                        "unsuspend",
                        "disable",
                        "reenable",
                        "sign-out-everywhere",
                        "link",
                        "suspend",
                        "force-password",
                        "cancel-force-password",
                      ]}
                      phoneCountryCode={s.phone_country_code}
                    />
                  ) : null}
                </div>
              </li>
            );
          })}
        </ul>
      </section>
    </>
  );
}
