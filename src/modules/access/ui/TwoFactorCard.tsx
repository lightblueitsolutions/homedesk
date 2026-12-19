"use client";

import { useState, type FormEvent } from "react";
import { t } from "@/core/i18n";
import { Toggle } from "@/core/ui/toggle";
import { errorKey, postJson } from "./post";

export interface TwoFactorSetup {
  key: string;
  qr: { size: number; d: string };
  sealed: string;
}

/**
 * The second step of a sign-in with the authenticator app (standard 6.1 §5.7): the app's 6-digit
 * code, or set the app up first (QR code or key, then its first code), or a Super Admin's backup
 * code. "Email me a code instead" appears only after a password and only when email sending is set
 * up; the server decides both and checks again.
 */
export function TwoFactorCard({
  step,
  setup,
  canUseEmail,
  canUseBackup,
  rememberDays,
}: {
  step: "app" | "app_setup";
  setup: TwoFactorSetup | null;
  canUseEmail: boolean;
  canUseBackup: boolean;
  rememberDays: number;
}) {
  const [mode, setMode] = useState<"code" | "backup">("code");
  const [code, setCode] = useState("");
  const [remember, setRemember] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [dead, setDead] = useState(false);

  async function submit(e: FormEvent) {
    e.preventDefault();
    const typed = code.trim();
    if (!typed) return;
    setBusy(true);
    setError(null);
    const res =
      mode === "backup"
        ? await postJson("/api/auth/two-factor/backup", { code: typed, remember })
        : step === "app_setup" && setup
          ? await postJson("/api/auth/two-factor/setup", {
              code: typed,
              sealed: setup.sealed,
              remember,
            })
          : await postJson("/api/auth/two-factor/app", { code: typed, remember });
    if (res.ok && typeof res.data.next === "string") {
      window.location.assign(res.data.next);
      return;
    }
    const key = errorKey(res.data, "wrong");
    setBusy(false);
    setCode("");
    if (key === "too_many" || key === "expired" || key === "address_blocked") setDead(true);
    setError(t(`access.code.errors.${key === "wrong" ? "wrongApp" : key}`));
  }

  async function sendEmailCode() {
    setError(null);
    const res = await postJson("/api/auth/two-factor/use-email", {});
    if (res.ok) window.location.reload();
    else setError(t(`access.code.errors.${errorKey(res.data, "not_waiting")}`));
  }

  if (dead) {
    return (
      <div className="auth-form">
        {error ? (
          <p className="auth-error" role="alert">
            {error}
          </p>
        ) : null}
        <div className="auth-links">
          <a className="auth-link auth-link--under" href="/sign-in">
            {t("access.code.startAgain")}
          </a>
        </div>
      </div>
    );
  }

  const settingUp = step === "app_setup" && mode === "code";
  return (
    <form className="auth-form" onSubmit={submit} noValidate>
      <div>
        <h2 className="auth-card__title">
          {mode === "backup"
            ? t("access.twoFactor.backupTitle")
            : settingUp
              ? t("access.twoFactor.setupTitle")
              : t("access.twoFactor.appTitle")}
        </h2>
        <p className="auth-card__line">
          {mode === "backup"
            ? t("access.twoFactor.backupLine")
            : settingUp
              ? t("access.twoFactor.setupLine")
              : t("access.twoFactor.appLine")}
        </p>
      </div>
      {settingUp && setup ? (
        <div className="tf-setup">
          <svg
            className="tf-setup__qr"
            viewBox={`-2 -2 ${setup.qr.size + 4} ${setup.qr.size + 4}`}
            role="img"
            aria-label={t("access.twoFactor.qrLabel")}
          >
            <rect x="-2" y="-2" width={setup.qr.size + 4} height={setup.qr.size + 4} fill="#fff" />
            <path d={setup.qr.d} fill="#000" />
          </svg>
          <p className="auth-line-note">{t("access.twoFactor.keyLine")}</p>
          <code className="tf-setup__key">{setup.key}</code>
        </div>
      ) : null}
      {settingUp && !setup ? (
        <p className="auth-error" role="alert">
          {t("access.twoFactor.setupUnavailable")}
        </p>
      ) : null}
      {error ? (
        <p className="auth-error" role="alert">
          {error}
        </p>
      ) : null}
      <label className="auth-label" htmlFor="tf-code">
        {mode === "backup" ? t("access.twoFactor.backupLabel") : t("access.twoFactor.codeLabel")}
      </label>
      <input
        id="tf-code"
        className="auth-input"
        value={code}
        onChange={(e) => setCode(e.target.value)}
        inputMode={mode === "backup" ? "text" : "numeric"}
        autoComplete="one-time-code"
        maxLength={mode === "backup" ? 20 : 6}
        autoFocus
      />
      {rememberDays > 0 ? (
        <Toggle
          checked={remember}
          onChange={setRemember}
          label={t("access.twoFactor.remember", { n: rememberDays })}
        />
      ) : null}
      <button
        type="submit"
        className="auth-primary"
        aria-busy={busy}
        disabled={busy || !code.trim()}
      >
        {busy ? t("access.code.working") : t("access.code.submit")}
      </button>
      <div className="auth-links">
        {mode === "backup" ? (
          <button
            type="button"
            className="auth-link auth-link--under"
            onClick={() => setMode("code")}
          >
            {t("access.twoFactor.useApp")}
          </button>
        ) : canUseBackup ? (
          <button
            type="button"
            className="auth-link auth-link--under"
            onClick={() => setMode("backup")}
          >
            {t("access.twoFactor.useBackup")}
          </button>
        ) : null}
        {canUseEmail ? (
          <button type="button" className="auth-link auth-link--under" onClick={sendEmailCode}>
            {t("access.twoFactor.useEmail")}
          </button>
        ) : null}
        <a className="auth-link auth-link--under" href="/sign-in">
          {t("access.code.startAgain")}
        </a>
      </div>
    </form>
  );
}

/** Under the email code: back to the authenticator, or a backup code (staff second step). */
export function EmailStepExtras({ canUseApp }: { canUseApp: boolean }) {
  const [error, setError] = useState<string | null>(null);
  if (!canUseApp) return null;
  async function backToApp() {
    const res = await postJson("/api/auth/two-factor/use-app", {});
    if (res.ok) window.location.reload();
    else setError(t(`access.code.errors.${errorKey(res.data, "not_waiting")}`));
  }
  return (
    <div className="auth-links">
      {error ? (
        <p className="auth-error" role="alert">
          {error}
        </p>
      ) : null}
      <button type="button" className="auth-link auth-link--under" onClick={backToApp}>
        {t("access.twoFactor.useApp")}
      </button>
    </div>
  );
}
