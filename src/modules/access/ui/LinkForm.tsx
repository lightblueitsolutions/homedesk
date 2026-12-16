"use client";

import { useState, type FormEvent } from "react";
import { ActionButton, Field, Input } from "@/core/ui";
import { t } from "@/core/i18n";
import { passwordProblem } from "@/core/auth/password-policy";
import { PasswordInput } from "./PasswordInput";
import { errorKey, postJson } from "./post";

/** Set-up or reset link: choose a password (and, for the Owner's set-up link, a username). */
export function LinkForm({
  token,
  chooseUsername,
  signInPath = "/sign-in",
}: {
  token: string;
  chooseUsername: boolean;
  /** Where to sign in afterwards: staff sign-in, or the platform sign-in for a platform user. */
  signInPath?: string;
}) {
  const [username, setUsername] = useState("");
  const [password, setPassword] = useState("");
  const [again, setAgain] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [done, setDone] = useState(false);
  const [busy, setBusy] = useState(false);

  async function submit(e: FormEvent) {
    e.preventDefault();
    const problem = passwordProblem(password);
    if (problem) return setError(t(`access.link.errors.${problem}`));
    if (password !== again) return setError(t("access.link.errors.mismatch"));
    setBusy(true);
    setError(null);
    const res = await postJson(
      "/api/auth/link",
      chooseUsername ? { token, password, username } : { token, password },
    );
    setBusy(false);
    if (res.ok) {
      setDone(true);
      return;
    }
    setError(t(`access.link.errors.${errorKey(res.data)}`));
  }

  if (done) {
    return (
      <div className="auth-form">
        <p className="auth-note" role="status">
          {t("access.link.done")}
        </p>
        <a className="auth-link" href={signInPath}>
          {t("access.link.goToSignIn")}
        </a>
      </div>
    );
  }
  return (
    <form className="auth-form" onSubmit={submit} noValidate>
      {error ? (
        <p className="auth-error" role="alert">
          {error}
        </p>
      ) : null}
      {chooseUsername ? (
        <Field
          label={t("access.link.chooseUsername")}
          hint={t("access.link.usernameHint")}
          id="username"
        >
          <Input
            id="username"
            name="username"
            value={username}
            onChange={(e) => setUsername(e.target.value.toLowerCase())}
            autoComplete="username"
            autoCapitalize="none"
            spellCheck={false}
            maxLength={30}
            required
          />
        </Field>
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
      <ActionButton
        busy={busy}
        doneLabel={false}
        type="submit"
        variant="primary"
        size="lg"
        fullWidth
      >
        {busy ? t("access.link.working") : t("access.link.submit")}
      </ActionButton>
    </form>
  );
}
