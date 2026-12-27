import { redirect } from "next/navigation";
import { t } from "@/core/i18n";
import { secondStep } from "@/core/auth/two-factor-steps";
import { newAuthenticator } from "@/core/auth/two-factor";
import { AuthFrame } from "@/modules/access/ui/AuthFrame";
import { OtpCard } from "@/modules/access/ui/OtpCard";
import { EmailStepExtras, TwoFactorCard } from "@/modules/access/ui/TwoFactorCard";

/**
 * The second step of a staff sign-in: the email code, or (standard 6.1 §5.7) the authenticator
 * app's code, setting the app up, or a Super Admin's backup code. The database says which.
 */
export default async function CodePage() {
  const s = await secondStep();
  if (s.instead === "released") redirect("/");
  const frame = (child: React.ReactNode) => (
    <AuthFrame
      title={t("access.signIn.welcome", { product: t("shell.product.name") })}
      subtitle={t(s.owed || s.instead ? "access.twoFactor.owedSubtitle" : "access.signIn.subtitle")}
    >
      {child}
    </AuthFrame>
  );
  if (s.instead === "use_password") {
    return frame(
      <div className="auth-form">
        <h2 className="auth-card__title">{t("access.twoFactor.passwordTitle")}</h2>
        <p className="auth-card__line">{t("access.twoFactor.passwordLine")}</p>
        <a className="auth-primary auth-primary--link" href="/sign-in">
          {t("access.twoFactor.passwordGo")}
        </a>
      </div>,
    );
  }
  if (s.waiting && (s.step === "app" || s.step === "app_setup")) {
    return frame(
      <TwoFactorCard
        step={s.step}
        setup={s.step === "app_setup" ? newAuthenticator(s.username ?? "") : null}
        canUseEmail={Boolean(s.can_use_email)}
        canUseBackup={Boolean(s.can_use_backup)}
        rememberDays={s.remember_days ?? 0}
      />,
    );
  }
  return frame(
    <OtpCard
      mode="session"
      backHref="/sign-in"
      startAgainHref="/sign-in"
      notSentYet={s.owed === true && s.code_sent === false}
      rememberDays={s.waiting ? (s.remember_days ?? 0) : 0}
      extra={s.waiting ? <EmailStepExtras canUseApp={Boolean(s.can_use_app)} /> : null}
    />,
  );
}
