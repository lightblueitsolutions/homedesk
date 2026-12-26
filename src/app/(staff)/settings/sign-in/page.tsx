import type { Metadata } from "next";
import Link from "next/link";
import { redirect } from "next/navigation";
import { PageHeader } from "@/core/ui";
import { t } from "@/core/i18n";
import { requireStaff } from "@/core/auth/access";
import { userClient } from "@/core/auth/supabase";
import { endSession, saveSignInRules } from "@/modules/access/server/session-actions";
import { setMobileSignIn } from "@/modules/access/server/two-factor-actions";
import { loadSessions } from "@/modules/access/server/sessions-data";
import { SessionList } from "@/modules/access/ui/SessionList";
import { MobileSignInToggle } from "@/modules/access/ui/SignInExtras";
import { SignInRulesForm } from "@/modules/access/ui/SignInRulesForm";
import "@/modules/access/ui/admin/admin.css";

export const metadata: Metadata = {
  title: `${t("settings.screens6.names.settings-sign-in")} · ${t("shell.product.name")}`,
};

interface Rules {
  idle_sign_out_minutes: number;
  daily_sign_out_time: string | null;
  time_zone: string;
  is_mobile_sign_in_on: boolean;
}

/**
 * Sign-in Rules (standard 6.1 §5.3, §5.5, §8; DL-3140..3142): the Super Admin's sign-out rules,
 * the mobile-number sign-in switch and everyone's signed-in devices, in one Rule Settings screen.
 * The database answers only the Super Admin and checks every change again.
 */
export default async function SignInRulesPage() {
  const me = await requireStaff();
  if (!me.isOwner) redirect("/settings");
  const db = await userClient();
  const [{ data }, sessions] = await Promise.all([
    db.rpc("sign_in_rules"),
    loadSessions(me.tenantId, "company"),
  ]);
  const rules = data as Rules | null;
  if (!rules) redirect("/settings");
  return (
    <div className="app-stack">
      <PageHeader title={t("settings.screens6.names.settings-sign-in")} />
      <p className="adm-muted">
        {t("access.signInRules.twoFactorWhere")}{" "}
        <Link href="/staff/roles">{t("access.signInRules.twoFactorLink")}</Link>
      </p>
      <SignInRulesForm
        initial={{
          idleSignOutMinutes: Number(rules.idle_sign_out_minutes),
          dailySignOutTime: rules.daily_sign_out_time ?? null,
          timeZone: rules.time_zone,
        }}
        save={saveSignInRules}
      />
      <section className="adm-panel">
        <h2 className="adm-panel__title">{t("access.signInRules.mobileTitle")}</h2>
        <MobileSignInToggle initial={Boolean(rules.is_mobile_sign_in_on)} save={setMobileSignIn} />
      </section>
      <section className="adm-panel">
        <h2 className="adm-panel__title">{t("access.sessions.companyTitle")}</h2>
        <p className="adm-muted">{t("access.sessions.companyHint")}</p>
        <SessionList rows={sessions} showNames endOne={endSession} />
      </section>
    </div>
  );
}
