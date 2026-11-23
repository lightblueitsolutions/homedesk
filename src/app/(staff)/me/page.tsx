import Link from "next/link";
import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { Card, PageHeader } from "@/core/ui";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { ProfilePasswordForm } from "@/modules/access/ui/ProfilePasswordForm";
import { loadHistorySwitches } from "@/modules/field/server/data";
import { HistorySwitch } from "@/modules/field/components/HistorySwitch";
import { PushToggle } from "@/modules/messaging/components/PushToggle";
import { RailToneSwitch } from "@/core/shell/RailToneSwitch";
import { setRailTone } from "./actions";
import "@/modules/access/ui/auth.css";

export const metadata: Metadata = {
  title: `${t("access.profile.title")} · ${t("shell.product.name")}`,
};

/**
 * My profile: who I am signed in as, my own location-history agreement (DL-086), and (only when
 * my company allows it) my own password.
 */
export default async function MyProfilePage() {
  const me = await requireStaff();
  const db = await userClient();
  const [location, profile] = await Promise.all([
    loadHistorySwitches(db, me.tenantId, me.staffId),
    db.from("staff_profiles").select("rail_tone").eq("id", me.staffId).maybeSingle(),
  ]);
  const railTone =
    (profile.data as { rail_tone?: string } | null)?.rail_tone === "light" ? "light" : "dark";
  const facts: [string, string][] = [
    [t("access.profile.name"), me.fullName],
    [t("access.profile.username"), me.username],
    [t("access.profile.company"), me.company],
    [t("access.profile.role"), me.roleName],
  ];
  return (
    <div className="app-stack">
      <PageHeader
        title={t("access.profile.title")}
        breadcrumbs={[t("access.profile.breadcrumb")]}
      />
      <Card>
        <dl className="profile-facts">
          {facts.map(([label, value]) => (
            <div key={label}>
              <dt>{label}</dt>
              <dd>{value}</dd>
            </div>
          ))}
        </dl>
      </Card>
      <Card
        title={t("field.history.consentTitle")}
        subtitle={location.companyKeeps ? undefined : t("field.history.consentCompanyOff")}
      >
        <HistorySwitch
          kind="consent"
          initial={location.myConsent}
          label={t("field.history.consentLabel")}
          hint={t("field.history.consentHint")}
        />
      </Card>
      <Card title={t("staffDocuments.mine.title")} subtitle={t("staffDocuments.mine.linkHint")}>
        <Link className="adm-link" href="/me/documents">
          {t("staffDocuments.mine.link")}
        </Link>
      </Card>
      <Card title={t("shell.railTone.title")}>
        <RailToneSwitch initial={railTone} save={setRailTone} />
      </Card>
      <Card title={t("messaging.push.title")}>
        <PushToggle />
      </Card>
      {me.mayChangeOwnPassword ? (
        <Card title={t("access.profile.passwordTitle")} subtitle={t("access.profile.passwordHint")}>
          <ProfilePasswordForm />
        </Card>
      ) : null}
    </div>
  );
}
