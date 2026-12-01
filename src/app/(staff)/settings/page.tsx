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
  type SettingsHomeSection,
} from "@/modules/settings/components/SettingsHome";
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

const SECTION_ICON: Record<string, string> = {
  company: "users",
  orders: "orders",
  field: "truck",
  money: "wallet",
  customers: "bell",
  more: "more",
};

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
  const sections: SettingsHomeSection[] = settingsSections(items).map((s) => ({
    id: s.id,
    title: t(`settings.home.sections.${s.id}`),
    hint: t(`settings.home.sections.${s.id}Hint`),
    icon: SECTION_ICON[s.id] ?? "settings",
    items: s.items.map((i) => ({
      id: i.id,
      label: t(i.labelKey),
      description: i.descriptionKey ? t(i.descriptionKey) : "",
      href: i.href,
      icon: i.icon,
    })),
  }));

  const db = await userClient();
  const { data: profile } = await db
    .from("staff_profiles")
    .select("rail_tone")
    .eq("id", me.staffId)
    .maybeSingle();
  const railTone =
    (profile as { rail_tone?: string } | null)?.rail_tone === "light" ? "light" : "dark";
  // The Owner reopens the setup wizard from here until it is finished (Phase 4 section 5).
  const setupOpen = me.isOwner && !(await loadSetup(db, me.tenantId)).finished;

  return (
    <div className="app-stack">
      <PageHeader title={t("settings.home.title")} />
      <p className="sh-intro">{t("settings.home.intro")}</p>
      <SettingsHome
        sections={sections}
        preferences={
          <>
            {setupOpen ? (
              <SettingsLinkRow
                href="/setup"
                icon="settings"
                label={t("setup.settingsLink")}
                description={t("setup.banner")}
              />
            ) : null}
            {me.isOwner ? (
              <SettingsLinkRow
                href="/export"
                icon="package"
                label={t("companyExport.settingsLink")}
                description={t("companyExport.intro")}
              />
            ) : null}
            <RailToneSwitch initial={railTone} save={setRailTone} />
            <SettingsLinkRow
              href="/me"
              icon="users"
              label={t("settings.home.items.profile")}
              description={t("settings.home.items.profileDesc")}
            />
          </>
        }
      />
    </div>
  );
}
