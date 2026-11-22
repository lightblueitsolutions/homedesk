"use client";

import { useState, type FormEvent } from "react";
import { Button, Field } from "@/core/ui";
import { t } from "@/core/i18n";
import { passwordProblem } from "@/core/auth/password-policy";
import { PasswordInput } from "./PasswordInput";
import { errorKey, postJson } from "./post";
import "./auth.css";

/** Shown in My profile only when the tenant lets staff change their own password. */
export function ProfilePasswordForm() {
  const [password, setPassword] = useState("");
  const [again, setAgain] = useState("");
  const [msg, setMsg] = useState<{ ok: boolean; text: string } | null>(null);
  const [busy, setBusy] = useState(false);

  async function submit(e: FormEvent) {
    e.preventDefault();
    const problem = passwordProblem(password);
    if (problem) return setMsg({ ok: false, text: t(`access.link.errors.${problem}`) });
    if (password !== again) return setMsg({ ok: false, text: t("access.link.errors.mismatch") });
    setBusy(true);
    const res = await postJson("/api/me/password", { password });
    setBusy(false);
    setPassword("");
    setAgain("");
    setMsg(
      res.ok
        ? { ok: true, text: t("access.profile.saved") }
        : {
            ok: false,
            text: t(
              `access.profile.errors.${errorKey(res.data) === "forbidden" ? "forbidden" : "unavailable"}`,
            ),
          },
    );
  }

  return (
    <form className="auth-form" onSubmit={submit} noValidate>
      {msg ? (
        <p className={msg.ok ? "auth-note" : "auth-error"} role={msg.ok ? "status" : "alert"}>
          {msg.text}
        </p>
      ) : null}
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
        <Button type="submit" variant="primary" disabled={busy}>
          {t("access.profile.save")}
        </Button>
      </div>
    </form>
  );
}
