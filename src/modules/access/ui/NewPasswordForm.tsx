"use client";

import { useState, type FormEvent } from "react";
import { useRouter } from "next/navigation";
import { ActionButton, Button, Field } from "@/core/ui";
import { t } from "@/core/i18n";
import { passwordProblem } from "@/core/auth/password-policy";
import { PasswordInput } from "./PasswordInput";
import { errorKey, postJson } from "./post";

/** The new password a manager asked for (standard step 9): two fields and a way out. */
export function NewPasswordForm() {
  const router = useRouter();
  const [password, setPassword] = useState("");
  const [again, setAgain] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  async function submit(e: FormEvent) {
    e.preventDefault();
    const problem = passwordProblem(password);
    if (problem) return setError(t(`access.newPassword.errors.${problem}`));
    if (password !== again) return setError(t("access.newPassword.errors.mismatch"));
    setBusy(true);
    setError(null);
    const res = await postJson("/api/auth/new-password", { password });
    if (res.ok) {
      const next =
        typeof res.data.next === "string" && res.data.next.startsWith("/") ? res.data.next : "/";
      window.location.assign(next);
      return;
    }
    setBusy(false);
    setError(t(`access.newPassword.errors.${errorKey(res.data)}`));
  }

  async function leave() {
    setBusy(true);
    await postJson("/api/auth/sign-out", {});
    router.replace("/sign-in");
    router.refresh();
  }

  return (
    <form className="auth-form" onSubmit={submit} noValidate>
      <p className="auth-note">{t("access.newPassword.line")}</p>
      {error ? (
        <p className="auth-error" role="alert">
          {error}
        </p>
      ) : null}
      <Field
        label={t("access.newPassword.password")}
        hint={t("access.newPassword.hint")}
        id="new-password"
      >
        <PasswordInput
          id="new-password"
          value={password}
          onChange={setPassword}
          autoComplete="new-password"
        />
      </Field>
      <Field label={t("access.newPassword.confirm")} id="confirm-password">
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
        {busy ? t("access.newPassword.working") : t("access.newPassword.submit")}
      </ActionButton>
      <Button type="button" variant="ghost" fullWidth disabled={busy} onClick={leave}>
        {t("access.newPassword.signOut")}
      </Button>
    </form>
  );
}
