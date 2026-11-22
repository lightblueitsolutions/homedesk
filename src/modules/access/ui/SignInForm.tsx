"use client";

import { useState, type FormEvent } from "react";
import { Button, Field, Input } from "@/core/ui";
import { t } from "@/core/i18n";
import { PasswordInput } from "./PasswordInput";
import { safeNext } from "./next-path";
import { errorKey, postJson } from "./post";

export function SignInForm({
  portal,
  notice,
  next,
}: {
  portal: "staff" | "platform";
  notice?: string;
  next?: string;
}) {
  const [username, setUsername] = useState("");
  const [password, setPassword] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  async function submit(e: FormEvent) {
    e.preventDefault();
    if (!username.trim() || !password) {
      setError(t("access.signIn.errors.missing"));
      return;
    }
    setBusy(true);
    setError(null);
    const res = await postJson("/api/auth/sign-in", { portal, username, password });
    if (res.ok && typeof res.data.next === "string") {
      const dest = safeNext(res.data.next, next);
      window.location.assign(dest);
      return;
    }
    setPassword("");
    setBusy(false);
    setError(t(`access.signIn.errors.${errorKey(res.data)}`));
  }

  return (
    <form className="auth-form" onSubmit={submit} noValidate>
      {notice ? (
        <p className="auth-note" role="status">
          {notice}
        </p>
      ) : null}
      {error ? (
        <p className="auth-error" role="alert">
          {error}
        </p>
      ) : null}
      <Field label={t("access.signIn.username")} id="username">
        <Input
          id="username"
          name="username"
          value={username}
          onChange={(e) => setUsername(e.target.value)}
          autoComplete="username"
          autoCapitalize="none"
          autoCorrect="off"
          spellCheck={false}
          maxLength={60}
          required
        />
      </Field>
      <Field label={t("access.signIn.password")} id="password">
        <PasswordInput
          id="password"
          value={password}
          onChange={setPassword}
          autoComplete="current-password"
        />
      </Field>
      <Button type="submit" variant="primary" size="lg" fullWidth disabled={busy}>
        {busy ? t("access.signIn.working") : t("access.signIn.submit")}
      </Button>
      {portal === "staff" ? (
        <div className="auth-links">
          <a className="auth-link" href="/sign-in/email-code">
            {t("access.signIn.useEmailCode")}
          </a>
          <p className="auth-help">{t("access.signIn.help")}</p>
        </div>
      ) : null}
    </form>
  );
}
