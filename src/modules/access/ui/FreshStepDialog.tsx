"use client";

import { useState } from "react";
import { Button, Dialog, Field, Input } from "@/core/ui";
import { t } from "@/core/i18n";
import { answered } from "@/core/idempotency/keyed";
import type { AdminResult } from "../admin-model";

export type FreshStepHow = "app" | "email";
export interface FreshStepStart {
  how: FreshStepHow;
  /** With the app: an email code may stand in for it, when the phone is lost. */
  orEmail: boolean;
}
export interface FreshStep {
  /** How this person gives a second step now; for "email" the code went out. `by` asks for that one. */
  start: (by?: "email") => Promise<AdminResult<FreshStepStart>>;
  give: (how: FreshStepHow, code: string) => Promise<AdminResult<unknown>>;
}

const wordsFor = (res: AdminResult<unknown>) =>
  res.ok ? "" : t(`access.admin.errors.${res.errors[0] ?? "failed"}`);

/**
 * Asks for a second step once more before a change that makes sign-in weaker (standard 8.1 §5.7,
 * DL-5872). `asked` comes from start(); null keeps the dialog closed.
 */
export function FreshStepDialog({
  asked,
  step,
  why = t("access.twoFactor.freshWhy"),
  onGiven,
  onCancel,
}: {
  asked: FreshStepStart | null;
  step: FreshStep;
  why?: string;
  onGiven: () => void;
  onCancel: () => void;
}) {
  const [code, setCode] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [emailed, setEmailed] = useState(false);
  const how = asked && emailed ? "email" : (asked?.how ?? null);

  async function give() {
    if (!how) return;
    setBusy(true);
    setError(null);
    const res = await answered(() => step.give(how, code.trim()));
    setBusy(false);
    setCode("");
    if (res.ok) {
      setEmailed(false);
      onGiven();
    } else setError(wordsFor(res));
  }
  async function email() {
    setBusy(true);
    setError(null);
    const res = await answered(() => step.start("email"));
    setBusy(false);
    if (res.ok) setEmailed(true);
    else setError(wordsFor(res));
  }
  function cancel() {
    setCode("");
    setError(null);
    setEmailed(false);
    onCancel();
  }

  return (
    <Dialog
      open={how !== null}
      onClose={cancel}
      title={t("access.twoFactor.freshTitle")}
      footer={
        <>
          <Button variant="ghost" onClick={cancel} disabled={busy}>
            {t("access.admin.cancel")}
          </Button>
          <Button variant="primary" onClick={give} disabled={busy || !/^\d{6}$/.test(code.trim())}>
            {t("access.twoFactor.confirmApp")}
          </Button>
        </>
      }
    >
      <div className="app-stack">
        <p>{why}</p>
        <p>{t(how === "email" ? "access.twoFactor.freshEmail" : "access.twoFactor.appLine")}</p>
        {how === "app" && !asked?.orEmail ? (
          <p className="adm-note">{t("access.twoFactor.freshLost")}</p>
        ) : null}
        <Field label={t("access.twoFactor.codeLabel")} id="tf-fresh-code">
          <Input
            id="tf-fresh-code"
            value={code}
            inputMode="numeric"
            autoComplete="one-time-code"
            maxLength={6}
            onChange={(e) => setCode(e.target.value)}
          />
        </Field>
        {error ? (
          <p className="auth-error" role="alert">
            {error}
          </p>
        ) : null}
        {how === "email" || asked?.orEmail ? (
          <div>
            <Button variant="ghost" size="sm" onClick={email} disabled={busy}>
              {t(how === "email" ? "access.twoFactor.freshAgain" : "access.twoFactor.freshByEmail")}
            </Button>
          </div>
        ) : null}
      </div>
    </Dialog>
  );
}
