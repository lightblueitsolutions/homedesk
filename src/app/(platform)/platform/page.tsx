import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { formatShortDate } from "@/core/dates";
import { requirePlatform } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { Button, Field, Select } from "@/core/ui";
import {
  TENANT_STATUSES,
  filterTenants,
  overBranchLimit,
  parseTenantFilter,
} from "@/modules/platform/model";
import { loadPlans, loadTenantList } from "@/modules/platform/server/data";
import "@/modules/platform/ui/platform-console.css";

export const metadata: Metadata = {
  title: `${t("platform.tenants.title")} · ${t("shell.product.name")}`,
};

const day = (d: string | null) => (d ? formatShortDate(new Date(`${d}T00:00:00Z`), "UTC") : "-");

/**
 * Tenants (Phase 4 section 3.2): name, plan, state, branches used and allowed, paid until, SMS
 * credits, map loads this month and created on, with filters by state and plan. Super admin and
 * Support (view only) both see it; the database returns nothing to anyone else.
 */
export default async function TenantsPage({
  searchParams,
}: {
  searchParams: Promise<{ status?: string; plan?: string }>;
}) {
  await requirePlatform();
  const filter = parseTenantFilter(await searchParams);
  const db = await userClient();
  const [all, plans] = await Promise.all([loadTenantList(db), loadPlans(db)]);
  const rows = all ? filterTenants(all, filter) : [];

  return (
    <>
      <header>
        <h1 className="platform-h1">{t("platform.tenants.title")}</h1>
      </header>

      <form className="pc-filters" method="get" aria-label={t("platform.tenants.filters")}>
        <Field label={t("platform.tenants.status")} id="f-status">
          <Select
            id="f-status"
            name="status"
            defaultValue={filter.status}
            options={[
              { value: "all", label: t("platform.tenants.anyStatus") },
              ...TENANT_STATUSES.map((s) => ({ value: s, label: t(`platform.status.${s}`) })),
            ]}
          />
        </Field>
        <Field label={t("platform.tenants.plan")} id="f-plan">
          <Select
            id="f-plan"
            name="plan"
            defaultValue={filter.plan}
            options={[
              { value: "all", label: t("platform.tenants.anyPlan") },
              ...plans.map((p) => ({ value: p.planKey, label: p.name })),
            ]}
          />
        </Field>
        <div className="pc-filters__actions">
          <Button type="submit" variant="secondary">
            {t("platform.tenants.apply")}
          </Button>
        </div>
      </form>

      {all === null ? (
        <p role="alert">{t("platform.tenants.loadError")}</p>
      ) : rows.length === 0 ? (
        <p>{all.length === 0 ? t("platform.tenants.empty") : t("platform.tenants.noMatch")}</p>
      ) : (
        <>
          <p className="pc-muted">
            {t("platform.tenants.count", { shown: rows.length, total: all.length })}
          </p>
          <div className="pc-head" aria-hidden="true">
            <span>{t("platform.tenants.name")}</span>
            <span>{t("platform.tenants.plan")}</span>
            <span>{t("platform.tenants.status")}</span>
            <span>{t("platform.tenants.branches")}</span>
            <span>{t("platform.tenants.paidUntil")}</span>
            <span>{t("platform.tenants.smsCredits")}</span>
            <span>{t("platform.tenants.mapLoads")}</span>
            <span>{t("platform.tenants.created")}</span>
          </div>
          <ul className="platform-list" aria-label={t("platform.tenants.title")}>
            {rows.map((r) => (
              <li key={r.tenantId} className="pc-row pc-row--tenant">
                <div className="pc-row__main">
                  <a className="platform-row__title" href={`/platform/tenants/${r.tenantId}`}>
                    {r.displayName}
                  </a>
                  <div className="platform-row__muted">
                    {r.legalName} · <span className="platform-code">{r.organisationId}</span>
                  </div>
                </div>
                <div>
                  <span className="platform-label">{t("platform.tenants.plan")}</span>
                  {r.planName ?? "-"}
                  {r.billingCycle ? (
                    <div className="pc-muted">{t(`platform.cycle.${r.billingCycle}`)}</div>
                  ) : null}
                </div>
                <div>
                  <span className="platform-label">{t("platform.tenants.status")}</span>
                  {r.status ? t(`platform.status.${r.status}`) : "-"}
                </div>
                <div>
                  <span className="platform-label">{t("platform.tenants.branches")}</span>
                  <span className={overBranchLimit(r) ? "pc-warn" : undefined}>
                    {t("platform.tenants.branchesOf", {
                      used: r.branchesUsed,
                      allowed: r.allowedBranches ?? "-",
                    })}
                  </span>
                </div>
                <div>
                  <span className="platform-label">{t("platform.tenants.paidUntil")}</span>
                  {r.paidUntil ? day(r.paidUntil) : t("platform.tenants.notSet")}
                </div>
                <div>
                  <span className="platform-label">{t("platform.tenants.smsCredits")}</span>
                  {r.smsCredits ?? "-"}
                </div>
                <div>
                  <span className="platform-label">{t("platform.tenants.mapLoads")}</span>
                  {r.mapLoadsThisMonth}
                </div>
                <div className="platform-row__muted">
                  <span className="platform-label">{t("platform.tenants.created")}</span>
                  {formatShortDate(new Date(r.createdAt))}
                </div>
              </li>
            ))}
          </ul>
        </>
      )}
    </>
  );
}
