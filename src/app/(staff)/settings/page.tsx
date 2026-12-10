import { companyPlan } from "@/core/auth/company-plan";
import { withoutOffModules } from "@/core/nav/modules";
import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { PageHeader } from "@/core/ui";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { settingsItems, settingsSections, type MenuAccess } from "@/core/nav/visible";
import { RailToneSwitch } from "@/core/shell/RailToneSwitch";
import { moduleRegistries } from "@/modules/registry.generated";
import {
  SettingsHome,
  SettingsLinkRow,
  SettingsScopeChip,
  type SettingsHomeSection,
  type SettingsScope,
} from "@/modules/settings/components/SettingsHome";
import { customerLabelVars, sampleCustomerLabel } from "@/modules/customers/lib/label";
import { setRailTone } from "../me/actions";
import { loadSetup } from "@/modules/setup/server/data";

export const metadata: Metadata = {
  title: `${t("settings.home.title")} · ${t("shell.product.name")}`,
};

/** The order rows show in inside each area; anything not listed follows, in menu order. */
const ORDER = [
  "settings-company",
  "company-branches",
  "company-staff",
  "company-roles",
  "settings-staff-document-types",
  "settings-ai-connector",
  "settings-dashboard",
  "settings-workspaces",
  "settings-stages",
  "jobs-settings",
  "settings-quick-entry",
  "settings-custom-fields",
  "settings-uploads",
  "messaging-lead-sound",
  "settings-delay-alerts",
  "complaints-settings",
  "settings-transport",
  "settings-vehicles",
  "settings-drivers",
  "field-location-settings",
  "settings-payment-modes",
  "settings-pay-later",
  "earnings-rules",
  "customers-flags",
  "messaging-settings",
  "settings-templates",
  "settings-sms",
];

/** Who may change it, from the same rule that hides the row (display only; each screen checks again). */
function scopeOf(i: { ownerOnly?: boolean; permission?: string }): SettingsScope {
  if (i.ownerOnly) return "ownerOnly";
  if (i.permission) return "roles";
  return "everyone";
}

/**
 * Settings: one page holding every setting the person may open, grouped into plain areas
 * (Ibrahim, 23 Nov: Settings is one button in the menu, not a list in it). Each screen still
 * checks the permission itself; this page only lists what the person may open.
 */
export default async function SettingsHomePage() {
  const me = await requireStaff();
  const access: MenuAccess = me.isOwner ? "all" : Object.keys(me.permissions);
  const rank = (id: string) => {
    const i = ORDER.indexOf(id);
    return i === -1 ? ORDER.length : i;
  };
  const plan = await companyPlan();
  const items = settingsItems(
    withoutOffModules(
      moduleRegistries.flatMap((r) => r.nav),
      plan?.modulesOff ?? [],
    ),
    access,
  ).sort((a, b) => rank(a.id) - rank(b.id));
  const db = await userClient();
  // The customer section carries the company's own word (for example "Members" or "Clients").
  const { data: words } = await db
    .from("tenant_settings")
    .select("customer_label_singular, customer_label_plural")
    .eq("tenant_id", me.tenantId)
    .maybeSingle();
  const vars = customerLabelVars(
    words
      ? { singular: words.customer_label_singular, plural: words.customer_label_plural }
      : sampleCustomerLabel,
  );
  const sections: SettingsHomeSection[] = settingsSections(items).map((s) => ({
    id: s.id,
    title: t(`settings.home.panels.${s.id}`, vars),
    hint: t(`settings.home.sections.${s.id}Hint`),
    icon: s.id,
    items: s.items.map((i) => ({
      id: i.id,
      label: t(i.labelKey, vars),
      description: i.descriptionKey ? t(i.descriptionKey, vars) : "",
      href: i.href,
      icon: i.icon,
      scope: scopeOf(i),
    })),
  }));

  const { data: profile } = await db
    .from("staff_profiles")
    .select("rail_tone")
    .eq("id", me.staffId)
    .maybeSingle();
  const railTone =
    (profile as { rail_tone?: string } | null)?.rail_tone === "dark" ? "dark" : "light";
  // The Owner reopens the setup wizard from here until it is finished (Phase 4 section 5).
  const setupOpen = me.isOwner && !(await loadSetup(db, me.tenantId)).finished;

  return (
    <div className="app-stack">
      <PageHeader title={t("settings.home.title")} />
      <p className="sh-intro">{t("settings.home.intro")}</p>
      <SettingsHome
        sections={sections}
        youTitle={t("settings.home.sections.you")}
        preferences={
          <>
            {setupOpen ? (
              <SettingsLinkRow
                href="/setup"
                scope="ownerOnly"
                label={t("setup.settingsLink")}
                description={t("setup.banner")}
              />
            ) : null}
            {me.isOwner ? (
              <SettingsLinkRow
                href="/export"
                scope="ownerOnly"
                label={t("companyExport.settingsLink")}
                description={t("companyExport.intro")}
              />
            ) : null}
            <RailToneSwitch
              initial={railTone}
              save={setRailTone}
              chip={<SettingsScopeChip scope="person" />}
            />
            <SettingsLinkRow
              href="/me"
              scope="person"
              label={t("settings.home.items.profile")}
              description={t("settings.home.items.profileDesc")}
            />
          </>
        }
      />
    </div>
  );
}
