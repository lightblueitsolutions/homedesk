import type { Metadata } from "next";
import Link from "next/link";
import { Badge, Card, PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { leaveSetting } from "@/modules/settings/server/frame";
import { userClient } from "@/core/auth/supabase";
import "@/modules/settings/components/subscription.css";
import { isBuiltModule } from "@/core/modules/built";
import { getFormats } from "@/core/regional/server";

export const metadata: Metadata = {
  title: `${t("settings.screens6.names.settings-subscription")} · ${t("shell.product.name")}`,
};

const MODULE_ORDER = [
  "customers",
  "jobs",
  "recurring_orders",
  "field",
  "money",
  "loyalty",
  "earnings",
  "messaging",
  "leads",
  "insights",
  "appointments",
];

/**
 * Subscription (standard 6.1 §8.5, DL-3330): view only, for every company. Plans change only in
 * HomeDesk's own console; the company sees its plan, its state, paid-until date, how many
 * locations it may have and which modules are on. Super Admin only by default (§8.5).
 */
export default async function SubscriptionPage() {
  const me = await requireStaff();
  if (!me.isOwner) await leaveSetting(me, "/settings/subscription");
  const db = await userClient();
  const [plan, branches, formats] = await Promise.all([
    db.rpc("my_company_plan"),
    db.from("branches").select("id", { count: "exact", head: true }).eq("is_active", true),
    getFormats(me.tenantId),
  ]);
  const p = (plan.data ?? {}) as {
    status?: string;
    plan_name?: string | null;
    paid_until?: string | null;
    allowed_branches?: number | null;
    modules?: Record<string, boolean>;
  };
  const status = p.status ?? "active";
  const modules = MODULE_ORDER.filter((k) => isBuiltModule(k) && p.modules && k in p.modules);
  const paidUntil = p.paid_until ? formats.day(p.paid_until) : t("settings.subscription.none");
  const facts: [string, string][] = [
    [t("settings.subscription.plan"), p.plan_name ?? t("settings.subscription.none")],
    [t("settings.subscription.paidUntil"), paidUntil],
    [
      t("settings.subscription.locations"),
      p.allowed_branches != null
        ? t("settings.subscription.locationsUsed", {
            used: branches.count ?? 0,
            allowed: p.allowed_branches,
          })
        : String(branches.count ?? 0),
    ],
  ];
  return (
    <div className="app-stack">
      <PageHeader
        title={t("settings.screens6.names.settings-subscription")}
        meta={
          <Badge tone={status === "active" ? "brand" : "warn"}>
            {t(`platform.status.${status}`)}
          </Badge>
        }
      />
      <p className="sub-intro">{t("settings.subscription.intro")}</p>
      <Card title={t("settings.subscription.planTitle")}>
        <dl className="sub-facts">
          {facts.map(([k, v]) => (
            <div key={k}>
              <dt>{k}</dt>
              <dd>{v}</dd>
            </div>
          ))}
        </dl>
      </Card>
      <Card title={t("settings.subscription.modulesTitle")}>
        <ul className="sub-modules">
          {modules.map((k) => (
            <li key={k}>
              <span>
                {t(
                  k === "appointments"
                    ? "settings.subscription.appointments"
                    : `platform.modules.${k}`,
                )}
              </span>
              <Badge tone={p.modules![k] ? "brand" : "neutral"}>
                {p.modules![k] ? t("settings.subscription.on") : t("settings.subscription.off")}
              </Badge>
            </li>
          ))}
        </ul>
      </Card>
      <p className="sub-intro">{t("settings.subscription.changeAsk")}</p>
      {/* Not a menu item of its own (standard 8.8): this card and the Audit Trail lead to it. */}
      <Card title={t("companyExport.menuName")}>
        <p className="sub-intro">{t("companyExport.menuDesc")}</p>
        <Link href="/export" className="hd-btn hd-btn--secondary">
          {t("companyExport.settingsLink")}
        </Link>
      </Card>
    </div>
  );
}
