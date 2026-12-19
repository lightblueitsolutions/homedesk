"use client";

import { useState, type FormEvent } from "react";
import { ChevronRight, Mail, User, ArrowLeft } from "lucide-react";
import { t } from "@/core/i18n";
import { OtpCard } from "./OtpCard";
import { PasswordInput } from "./PasswordInput";
import { safeNext } from "./next-path";
import { errorKey, postJson } from "./post";

type View = "password" | "methods" | "identify" | "code";

/**
 * The whole sign-in card: password, the list of OTP methods, identify, and enter the OTP.
 * Only the staff portal offers OTP today; the platform portal shows the password view alone.
 */
export function SignInFlow({
  portal,
  next,
  start = "password",
  emailReady = true,
}: {
  portal: "staff" | "platform";
  next?: string;
  start?: "password" | "identify";
  /**
   * Email sending is set up. Until it is, no email-code sign-in is offered (Ibrahim, 12 Dec 2026):
   * no "Forgot password" by code and no "Sign in another way" (DL-3125).
   */
  emailReady?: boolean;
}) {
  const [view, setView] = useState<View>(emailReady ? start : "password");
  const [forgot, setForgot] = useState(false);
  const [username, setUsername] = useState("");
  const [password, setPassword] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const offersOtp = portal === "staff" && emailReady;

  function go(v: View, isForgot = false) {
    setError(null);
    setForgot(isForgot);
    setView(v);
  }

  async function submitPassword(e: FormEvent) {
    e.preventDefault();
    if (!username.trim() || !password) {
      setError(t("access.signIn.errors.missing"));
      return;
    }
    setBusy(true);
    setError(null);
    const res = await postJson("/api/auth/sign-in", { portal, username, password });
    if (res.ok && typeof res.data.next === "string") {
      window.location.assign(safeNext(res.data.next, next));
      return;
    }
    setPassword("");
    setBusy(false);
    setError(t(`access.signIn.errors.${errorKey(res.data)}`));
  }

  async function sendOtp(e: FormEvent) {
    e.preventDefault();
    if (!username.trim()) {
      setError(t("access.code.identityMissing"));
      return;
    }
    setBusy(true);
    setError(null);
    const res = await postJson("/api/auth/code-only/start", { username });
    setBusy(false);
    if (res.ok) setView("code");
    else setError(t(`access.signIn.errors.${errorKey(res.data)}`));
  }

  const alert = error ? (
    <p className="auth-error" role="alert">
      {error}
    </p>
  ) : null;

  const identityField = (
    <div>
      <label className="auth-label" htmlFor="username">
        {t("access.signIn.identity")}
      </label>
      <div className="auth-box">
        <User className="auth-box__icon" size={20} aria-hidden="true" />
        <input
          id="username"
          name="username"
          className="auth-input"
          value={username}
          onChange={(e) => setUsername(e.target.value)}
          placeholder={t("access.signIn.identityPlaceholder")}
          autoComplete="username"
          autoCapitalize="none"
          autoCorrect="off"
          spellCheck={false}
          maxLength={254}
        />
      </div>
    </div>
  );

  if (view === "code")
    return (
      <OtpCard
        mode="codeOnly"
        username={username}
        onBack={() => go("identify", forgot)}
        onStartAgain={() => go("methods", forgot)}
        nextPath={forgot ? "/me" : undefined}
      />
    );

  if (view === "methods")
    return (
      <div className="auth-form">
        <div>
          <h2 className="auth-card__title">{t("access.signIn.anotherWay")}</h2>
          <p className="auth-card__line">
            {forgot ? t("access.signIn.forgotLine") : t("access.signIn.chooseLine")}
          </p>
        </div>
        <button type="button" className="auth-method" onClick={() => go("identify", forgot)}>
          <span className="auth-method__chip">
            <Mail size={22} aria-hidden="true" />
          </span>
          <span className="auth-method__text">
            <span className="auth-method__title">{t("access.signIn.viaEmail")}</span>
            <span className="auth-method__help">{t("access.signIn.viaEmailHelp")}</span>
          </span>
          <ChevronRight size={20} aria-hidden="true" />
        </button>
        <div className="auth-links">
          <button
            type="button"
            className="auth-link auth-link--back"
            onClick={() => go("password")}
          >
            <ArrowLeft size={16} aria-hidden="true" /> {t("access.signIn.backToPassword")}
          </button>
        </div>
      </div>
    );

  if (view === "identify")
    return (
      <form className="auth-form" onSubmit={sendOtp} noValidate>
        <div>
          <h2 className="auth-card__title">{t("access.code.emailTitle")}</h2>
          <p className="auth-card__line">{t("access.code.emailLine")}</p>
        </div>
        {alert}
        {identityField}
        <button type="submit" className="auth-primary" aria-busy={busy} disabled={busy}>
          {t("access.code.sendOtp")}
        </button>
        <div className="auth-links">
          <button
            type="button"
            className="auth-link auth-link--under"
            onClick={() => go("methods", forgot)}
          >
            {t("access.signIn.otherWays")}
          </button>
        </div>
      </form>
    );

  return (
    <form className="auth-form" onSubmit={submitPassword} noValidate>
      {alert}
      {identityField}
      <div>
        <label className="auth-label" htmlFor="password">
          {t("access.signIn.password")}
        </label>
        <PasswordInput
          id="password"
          value={password}
          onChange={setPassword}
          autoComplete="current-password"
          placeholder={t("access.signIn.passwordPlaceholder")}
        />
      </div>
      <button type="submit" className="auth-primary" aria-busy={busy} disabled={busy}>
        {busy ? t("access.signIn.working") : t("access.signIn.submit")}
      </button>
      {offersOtp ? (
        <>
          <div className="auth-links">
            <button
              type="button"
              className="auth-link auth-link--under"
              onClick={() => go("methods", true)}
            >
              {t("access.signIn.forgot")}
            </button>
          </div>
          <div className="auth-or" role="separator">
            <span>{t("access.signIn.or")}</span>
          </div>
          <button type="button" className="auth-secondary" onClick={() => go("methods")}>
            <Mail size={20} aria-hidden="true" /> {t("access.signIn.anotherWay")}
          </button>
        </>
      ) : null}
    </form>
  );
}
