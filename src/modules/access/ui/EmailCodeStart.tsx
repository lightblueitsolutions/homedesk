"use client";

import { useState, type FormEvent } from "react";
import { Button, Field, Input } from "@/core/ui";
import { t } from "@/core/i18n";
import { CodeForm } from "./CodeForm";
import { errorKey, postJson } from "./post";

/** Code-only sign-in: username first, then the code. The answer never says whether the username exists. */
export function EmailCodeStart() {
  const [username, setUsername] = useState("");
  const [sent, setSent] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  async function submit(e: FormEvent) {
    e.preventDefault();
    if (!username.trim()) return;
    setBusy(true);
    setError(null);
    const res = await postJson("/api/auth/code-only/start", { username });
    setBusy(false);
    if (res.ok) setSent(true);
    else setError(t(`access.signIn.errors.${errorKey(res.data)}`));
  }

  if (sent) {
    return (
      <>
        <p className="auth-note" role="status">
          {t("access.code.sent")}
        </p>
        <CodeForm mode="codeOnly" restartHref="/sign-in/email-code" />
      </>
    );
  }
  return (
    <form className="auth-form" onSubmit={submit} noValidate>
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
      <Button type="submit" variant="primary" size="lg" fullWidth disabled={busy}>
        {t("access.code.send")}
      </Button>
      <div className="auth-links">
        <a className="auth-link" href="/sign-in">
          {t("access.signIn.usePassword")}
        </a>
      </div>
    </form>
  );
}
