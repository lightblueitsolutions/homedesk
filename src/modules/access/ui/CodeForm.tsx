"use client";

import { useState, type FormEvent } from "react";
import { Button, Field, Input } from "@/core/ui";
import { t } from "@/core/i18n";
import { errorKey, postJson } from "./post";

/**
 * The 6-digit email code. mode "session": after a password (password + code, super admin).
 * mode "codeOnly": the tenant signs in with email codes only.
 */
export function CodeForm({
  mode,
  restartHref,
}: {
  mode: "session" | "codeOnly";
  restartHref: string;
}) {
  const [code, setCode] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [note, setNote] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [dead, setDead] = useState(false);

  async function submit(e: FormEvent) {
    e.preventDefault();
    setBusy(true);
    setError(null);
    setNote(null);
    const res = await postJson(
      mode === "session" ? "/api/auth/code" : "/api/auth/code-only/verify",
      {
        code: code.trim(),
      },
    );
    if (res.ok && typeof res.data.next === "string") {
      window.location.assign(res.data.next);
      return;
    }
    const key = errorKey(res.data, "wrong");
    setBusy(false);
    setCode("");
    if (
      key === "too_many" ||
      key === "address_blocked" ||
      (mode === "codeOnly" && key === "expired")
    )
      setDead(true);
    setError(t(`access.code.errors.${key}`));
  }

  async function resend() {
    setError(null);
    const res = await postJson("/api/auth/code/resend", {});
    if (res.ok) setNote(t("access.code.resent"));
    else setError(t(`access.code.errors.${errorKey(res.data, "not_waiting")}`));
  }

  return (
    <form className="auth-form auth-code" onSubmit={submit} noValidate>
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
          <Field label={t("access.code.label")} id="code">
            <Input
              id="code"
              name="code"
              value={code}
              onChange={(e) => setCode(e.target.value.replace(/\D/g, "").slice(0, 6))}
              inputMode="numeric"
              autoComplete="one-time-code"
              pattern="[0-9]{6}"
              maxLength={6}
              required
            />
          </Field>
          <Button
            type="submit"
            variant="primary"
            size="lg"
            fullWidth
            disabled={busy || code.length !== 6}
          >
            {busy ? t("access.code.working") : t("access.code.submit")}
          </Button>
        </>
      ) : null}
      <div className="auth-links">
        {mode === "session" && !dead ? (
          <button type="button" className="auth-link" onClick={resend}>
            {t("access.code.resend")}
          </button>
        ) : null}
        <a className="auth-link" href={restartHref}>
          {t("access.code.startOver")}
        </a>
      </div>
    </form>
  );
}
