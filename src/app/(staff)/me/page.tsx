import Link from "next/link";
import type { Metadata } from "next";
import { t } from "@/core/i18n";
import { Card, CopyButton, PageHeader } from "@/core/ui";
import { can, requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { ProfilePasswordForm } from "@/modules/access/ui/ProfilePasswordForm";
import { loadHistorySwitches } from "@/modules/field/server/data";
import { HistorySwitch } from "@/modules/field/components/HistorySwitch";
import { PushToggle } from "@/modules/messaging/components/PushToggle";
import { LANDING_PAGES } from "@/core/nav/landing";
import { RailToneSwitch } from "@/core/shell/RailToneSwitch";
import { LandingPagePicker } from "@/modules/access/ui/LandingPagePicker";
import { MySignIns } from "@/modules/access/ui/MySignIns";
import { MyDetailsForm } from "@/modules/access/ui/MyDetailsForm";
import { saveMyDetails, saveMyNewOrderAlert } from "@/modules/access/server/admin-actions";
import { NewOrderAlertToggle } from "@/modules/messaging/components/NewOrderAlertToggle";
import { getRegionalSettings } from "@/core/regional/server";
import { setLandingPage, setRailTone } from "./actions";
import { removeStaffPhoto, setStaffPhoto } from "@/modules/field-extras/server/actions";
import { StaffPhotoPanel } from "@/modules/field-extras/ui/StaffPhotoPanel";
import { SessionList } from "@/modules/access/ui/SessionList";
import { loadSessions } from "@/modules/access/server/sessions-data";
import { endMyOtherSessions, endSession } from "@/modules/access/server/session-actions";
import { isEmailConfigured } from "@/core/auth/email";
import { MyTwoFactor, type TwoFactorState } from "@/modules/access/ui/TwoFactorPanels";
import { MyUsernameForm } from "@/modules/access/ui/SignInExtras";
import {
  changeMyUsername,
  confirmMyAuthenticator,
  makeMyBackupCodes,
  setMyTwoFactor,
  giveFreshStep,
  startFreshStep,
  startMyAuthenticator,
} from "@/modules/access/server/two-factor-actions";
import "@/modules/access/ui/auth.css";
import { getFormats } from "@/core/regional/server";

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
  const [
    location,
    profile,
    photo,
    choices,
    recovery,
    sessions,
    twoFactor,
    formats,
    regional,
    organisation,
  ] = await Promise.all([
    loadHistorySwitches(db, me.tenantId, me.staffId),
    db
      .from("staff_profiles")
      .select("rail_tone, landing_page, user_number, mobile, new_order_alert_since")
      .eq("id", me.staffId)
      .maybeSingle(),
    db.from("staff_photos").select("id").eq("staff_id", me.staffId).maybeSingle(),
    db.rpc("my_landing_choices"),
    me.mayChangeOwnPassword ? db.rpc("my_password_recovery") : Promise.resolve({ data: false }),
    loadSessions(me.tenantId, "mine"),
    db.rpc("my_two_factor", { p_email_ready: isEmailConfigured() }),
    getFormats(me.tenantId),
    getRegionalSettings(me.tenantId),
    db.rpc("my_organisation_id"),
  ]);
  const tf = twoFactor.data as TwoFactorState | null;
  const userNumber = (profile.data as { user_number?: string | null } | null)?.user_number;
  const railTone =
    (profile.data as { rail_tone?: string } | null)?.rail_tone === "dark" ? "dark" : "light";
  const landing = (profile.data as { landing_page?: string | null } | null)?.landing_page ?? "";
  const options = ((choices.data as { key: string }[] | null) ?? []).flatMap((c) => {
    const page = LANDING_PAGES.find((p) => p.key === c.key);
    return page ? [{ value: page.key, label: t(page.labelKey) }] : [];
  });
  const mine = profile.data as { mobile: string; new_order_alert_since: string | null } | null;
  const facts: [string, string][] = [
    [t("access.profile.name"), me.fullName],
    [t("access.profile.username"), me.username],
    [t("access.profile.company"), me.company],
    [t("access.profile.role"), me.roleName],
  ];
  // Support asks for these two (standard 8.1 §7.3). Not yet given: no line.
  const ids = [
    [t("access.admin.company.organisationId"), organisation.data as string | null],
    [t("access.userId"), userNumber],
  ].filter((x): x is [string, string] => Boolean(x[1]));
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
        <dl className="profile-ids">
          {ids.map(([label, value]) => (
            <div key={label}>
              <dt>{label}</dt>
              <dd>
                {value}
                <CopyButton value={value} what={label} />
              </dd>
            </div>
          ))}
        </dl>
      </Card>
      {mine ? (
        <Card title={t("access.profile.detailsTitle")}>
          <MyDetailsForm
            initial={{ fullName: me.fullName, mobile: mine.mobile }}
            countryCode={regional?.phoneCountryCode ?? ""}
            save={saveMyDetails}
          />
        </Card>
      ) : null}
      <Card title={t("access.profile.usernameChange")}>
        <MyUsernameForm initial={me.username} save={changeMyUsername} />
      </Card>
      <StaffPhotoPanel
        name={me.fullName}
        hasPhoto={Boolean(photo.data)}
        forSelf
        save={setStaffPhoto}
        remove={removeStaffPhoto}
      />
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
      <Card title={t("shell.landing.title")}>
        <LandingPagePicker
          initial={options.some((o) => o.value === landing) ? landing : ""}
          options={options}
          save={setLandingPage}
        />
      </Card>
      <Card title={t("shell.railTone.title")}>
        <RailToneSwitch initial={railTone} save={setRailTone} />
      </Card>
      <Card title={t("messaging.push.title")}>
        <PushToggle />
        {can(me, "jobs.view_queue") ? (
          <NewOrderAlertToggle
            initial={Boolean(mine?.new_order_alert_since)}
            save={saveMyNewOrderAlert}
          />
        ) : null}
      </Card>
      {/* A Super Admin sets it up before they ask it of a role (standard 8.1 §5.7, DL-5943). */}
      {tf && (tf.mode !== "off" || tf.has_app || me.isOwner) ? (
        <div id="two-step" className="auth-anchor">
          <Card title={t("access.twoFactor.title")} subtitle={t("access.twoFactor.myHint")}>
            <MyTwoFactor
              state={tf}
              startsAt={tf.starts_at ? formats.dateTime(tf.starts_at) : undefined}
              setOn={setMyTwoFactor}
              start={startMyAuthenticator}
              confirm={confirmMyAuthenticator}
              makeCodes={makeMyBackupCodes}
              freshStep={{ start: startFreshStep, give: giveFreshStep }}
            />
          </Card>
        </div>
      ) : null}
      <Card title={t("access.sessions.mineTitle")} subtitle={t("access.sessions.mineHint")}>
        <SessionList rows={sessions} endOne={endSession} endOthers={endMyOtherSessions} />
      </Card>
      <MySignIns formats={formats} />
      {me.mayChangeOwnPassword ? (
        <Card title={t("access.profile.passwordTitle")} subtitle={t("access.profile.passwordHint")}>
          <ProfilePasswordForm recovery={recovery.data === true} />
        </Card>
      ) : null}
    </div>
  );
}
