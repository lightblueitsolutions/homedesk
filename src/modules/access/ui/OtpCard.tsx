"use client";

import {
  useEffect,
  useRef,
  useState,
  type ClipboardEvent,
  type FormEvent,
  type KeyboardEvent,
  type ReactNode,
} from "react";
import { ArrowLeft } from "lucide-react";
import { t } from "@/core/i18n";
import { Toggle } from "@/core/ui/toggle";
import { errorKey, postJson } from "./post";

const RESEND_WAIT = 30;
const MAX_SENDS = 3;

/**
 * Enter the 6-digit OTP. mode "session": after a password (new device / super admin).
 * mode "codeOnly": signed in with an OTP alone. The screen counts sends and the 30 s wait itself;
 * the server keeps its own limits and answers either way.
 */
export function OtpCard({
  mode,
  username,
  onBack,
  onStartAgain,
  backHref,
  startAgainHref,
  nextPath,
  rememberDays = 0,
  extra,
  notSentYet = false,
}: {
  mode: "session" | "codeOnly";
  /** What was typed on the identify step (kept in memory only), used to ask for a fresh code. */
  username?: string;
  onBack?: () => void;
  onStartAgain?: () => void;
  backHref?: string;
  startAgainHref?: string;
  /** Forgot password: after the code, open My profile to choose a new password (DL-2881). */
  nextPath?: string;
  /** Two-factor by email code (standard 6.1 §5.7): offer to remember this computer for these days. */
  rememberDays?: number;
  /** Other ways to finish the second step (authenticator, backup code), shown under the links. */
  extra?: ReactNode;
  /** An open session was sent here (DL-5943): no code went out yet, the person asks for it. */
  notSentYet?: boolean;
}) {
  const [remember, setRemember] = useState(false);
  const [digits, setDigits] = useState<string[]>(["", "", "", "", "", ""]);
  const [error, setError] = useState<string | null>(null);
  const [note, setNote] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [dead, setDead] = useState(false);
  const [sends, setSends] = useState(notSentYet ? 0 : 1);
  const [wait, setWait] = useState(notSentYet ? 0 : RESEND_WAIT);
  const refs = useRef<Array<HTMLInputElement | null>>([]);
  const code = digits.join("");

  useEffect(() => {
    if (wait <= 0) return;
    const id = setTimeout(() => setWait((w) => w - 1), 1000);
    return () => clearTimeout(id);
  }, [wait]);

  function setAt(i: number, v: string) {
    setDigits((d) => d.map((x, k) => (k === i ? v : x)));
  }
  function onInput(i: number, raw: string) {
    const v = raw.replace(/\D/g, "");
    if (!v) return setAt(i, "");
    if (v.length > 1) return fill(v);
    setAt(i, v);
    if (i < 5) refs.current[i + 1]?.focus();
  }
  function fill(v: string) {
    const only = v.replace(/\D/g, "").slice(0, 6);
    if (!only) return;
    setDigits(Array.from({ length: 6 }, (_, k) => only[k] ?? ""));
    refs.current[Math.min(only.length, 5)]?.focus();
  }
  function onKey(i: number, e: KeyboardEvent<HTMLInputElement>) {
    if (e.key === "Backspace" && !digits[i] && i > 0) {
      refs.current[i - 1]?.focus();
      setAt(i - 1, "");
    }
  }
  function onPaste(e: ClipboardEvent<HTMLInputElement>) {
    e.preventDefault();
    fill(e.clipboardData.getData("text"));
  }

  async function submit(e: FormEvent) {
    e.preventDefault();
    if (code.length !== 6) return;
    setBusy(true);
    setError(null);
    setNote(null);
    const res = await postJson(
      mode === "session" ? "/api/auth/code" : "/api/auth/code-only/verify",
      mode === "session" && rememberDays > 0 ? { code, remember } : { code },
    );
    if (res.ok && typeof res.data.next === "string") {
      // The forgot-password path goes to My profile, unless the server sends the person elsewhere
      // first (a new password asked for, or the company is read-only).
      const usual = res.data.next === "/" || res.data.next === "/field";
      window.location.assign(nextPath && usual ? nextPath : res.data.next);
      return;
    }
    const key = errorKey(res.data, "wrong");
    setBusy(false);
    setDigits(["", "", "", "", "", ""]);
    if (
      key === "too_many" ||
      key === "address_blocked" ||
      (mode === "codeOnly" && key === "expired")
    )
      setDead(true);
    else refs.current[0]?.focus();
    setError(t(`access.code.errors.${key}`));
  }

  async function resend() {
    if (wait > 0 || sends >= MAX_SENDS) return;
    setError(null);
    const res =
      mode === "session"
        ? await postJson("/api/auth/code/resend", {})
        : await postJson("/api/auth/code-only/start", { username: username ?? "" });
    if (res.ok) {
      setNote(sends === 0 ? null : t("access.code.resent"));
      setSends((n) => n + 1);
      setWait(RESEND_WAIT);
    } else {
      setError(t(`access.code.errors.${errorKey(res.data, "not_waiting")}`));
    }
  }

  async function firstCode() {
    setBusy(true);
    await resend();
    setBusy(false);
  }

  const backControl = onBack ? (
    <button type="button" className="auth-link auth-link--back" onClick={onBack}>
      <ArrowLeft size={16} aria-hidden="true" /> {t("access.code.back")}
    </button>
  ) : backHref ? (
    <a className="auth-link auth-link--back" href={backHref}>
      <ArrowLeft size={16} aria-hidden="true" /> {t("access.code.back")}
    </a>
  ) : null;

  const startAgain = onStartAgain ? (
    <button type="button" className="auth-link auth-link--under" onClick={onStartAgain}>
      {t("access.code.startAgain")}
    </button>
  ) : (
    <a className="auth-link auth-link--under" href={startAgainHref ?? "/sign-in"}>
      {t("access.code.startAgain")}
    </a>
  );

  if (sends === 0) {
    return (
      <div className="auth-form">
        <div>
          <h2 className="auth-card__title">{t("access.twoFactor.emailTitle")}</h2>
          <p className="auth-card__line">{t("access.twoFactor.emailLine")}</p>
        </div>
        {error ? (
          <p className="auth-error" role="alert">
            {error}
          </p>
        ) : null}
        <button
          type="button"
          className="auth-primary"
          aria-busy={busy}
          disabled={busy}
          onClick={firstCode}
        >
          {t("access.twoFactor.emailGo")}
        </button>
        {extra}
      </div>
    );
  }

  return (
    <form className="auth-form" onSubmit={submit} noValidate>
      <div>
        <h2 className="auth-card__title">{t("access.code.enterTitle")}</h2>
        <p className="auth-card__line">
          {mode === "session" ? t("access.code.newDeviceLine") : t("access.code.enterLine")}
        </p>
      </div>
      {note ? (
        <p className="auth-note" role="status">
          {note}
        </p>
      ) : null}
      {error ? (
        <p className="auth-error" role="alert">
          {error}
        </p>
      ) : null}
      {!dead ? (
        <>
          <div role="group" aria-labelledby="otp-label">
            <span id="otp-label" className="auth-label">
              {t("access.code.otpLabel")}
            </span>
            <div className="auth-otp">
              {digits.map((d, i) => (
                <input
                  key={i}
                  ref={(el) => {
                    refs.current[i] = el;
                  }}
                  className="auth-otp__box"
                  value={d}
                  inputMode="numeric"
                  autoComplete={i === 0 ? "one-time-code" : "off"}
                  aria-label={t("access.code.digit", { n: i + 1 })}
                  maxLength={6}
                  onChange={(e) => onInput(i, e.target.value)}
                  onKeyDown={(e) => onKey(i, e)}
                  onPaste={onPaste}
                  onFocus={(e) => e.target.select()}
                />
              ))}
            </div>
          </div>
          {mode === "session" && rememberDays > 0 ? (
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
            disabled={busy || code.length !== 6}
          >
            {busy ? t("access.code.working") : t("access.code.submit")}
          </button>
          <div className="auth-links">
            {sends >= MAX_SENDS ? (
              <p className="auth-line-note">
                {t("access.code.lastResend")} {startAgain}
              </p>
            ) : wait > 0 ? (
              <span className="auth-line-note">{t("access.code.resendIn", { s: wait })}</span>
            ) : (
              <button type="button" className="auth-link auth-link--under" onClick={resend}>
                {t("access.code.resendNow")}
              </button>
            )}
            {backControl}
          </div>
          {extra}
        </>
      ) : (
        <div className="auth-links">{startAgain}</div>
      )}
    </form>
  );
}
