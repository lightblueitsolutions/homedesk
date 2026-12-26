"use client";

import { useState, type FormEvent } from "react";
import { ActionButton, Field, SavedSignal, isSavedNote } from "@/core/ui";
import { t } from "@/core/i18n";
import { passwordProblem } from "@/core/auth/password-policy";
import { PasswordInput } from "./PasswordInput";
import { errorKey, postJson } from "./post";
import "./auth.css";

/**
 * Shown in My profile only when the tenant lets staff change their own password. Just after
 * signing in with an email code (forgot password), the current password is not asked for.
 */
export function ProfilePasswordForm({ recovery = false }: { recovery?: boolean }) {
  const [current, setCurrent] = useState("");
  const [password, setPassword] = useState("");
  const [again, setAgain] = useState("");
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);
  const [busy, setBusy] = useState(false);

  async function submit(e: FormEvent) {
    e.preventDefault();
    if (!current && !recovery)
      return setMsg({ ok: false, text: t("access.profile.errors.wrong_current") });
    const problem = passwordProblem(password);
    if (problem) return setMsg({ ok: false, text: t(`access.link.errors.${problem}`) });
    if (password !== again) return setMsg({ ok: false, text: t("access.link.errors.mismatch") });
    setBusy(true);
    const res = await postJson("/api/me/password", { currentPassword: current, password });
    setBusy(false);
    setCurrent("");
    setPassword("");
    setAgain("");
    setMsg(
      res.ok
        ? { ok: true, text: t("access.profile.saved") }
        : {
            ok: false,
            text: t(`access.profile.errors.${profileError(errorKey(res.data))}`),
          },
    );
  }

  return (
    <form className="auth-form" onSubmit={submit} noValidate>
      <SavedSignal show={isSavedNote(msg)} message={msg?.text} />
      {msg && !isSavedNote(msg) ? (
        <p className={msg.ok ? "auth-note" : "auth-error"} role={msg.ok ? "status" : "alert"}>
          {msg.text}
        </p>
      ) : null}
      {recovery ? (
        <p className="auth-note">{t("access.profile.recoveryLine")}</p>
      ) : (
        <Field label={t("access.profile.currentPassword")} id="current-password">
          <PasswordInput
            id="current-password"
            value={current}
            onChange={setCurrent}
            autoComplete="current-password"
          />
        </Field>
      )}
      <Field
        label={t("access.link.newPassword")}
        hint={t("access.link.passwordHint")}
        id="new-password"
      >
        <PasswordInput
          id="new-password"
          value={password}
          onChange={setPassword}
          autoComplete="new-password"
        />
      </Field>
      <Field label={t("access.link.confirmPassword")} id="confirm-password">
        <PasswordInput
          id="confirm-password"
          value={again}
          onChange={setAgain}
          autoComplete="new-password"
        />
      </Field>
      <div>
        <ActionButton busy={busy} doneLabel={false} type="submit" variant="primary">
          {t("access.profile.save")}
        </ActionButton>
      </div>
    </form>
  );
}

function profileError(
  key: string | undefined,
): "forbidden" | "wrong_current" | "wait_a_minute" | "unavailable" {
  return key === "forbidden" || key === "wrong_current" || key === "wait_a_minute"
    ? key
    : "unavailable";
}
