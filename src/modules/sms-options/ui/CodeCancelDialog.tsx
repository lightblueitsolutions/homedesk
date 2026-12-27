"use client";
import { isUnanswered, keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useRef, useState } from "react";
import { Button, Dialog, Field, Input, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import type { CancelCategory } from "@/modules/jobs/model";
import { parseCode, type SmsOptionError, type SmsOptionResult } from "../model";
import { SmsOptionErrors } from "./Errors";
import "./sms-options.css";

export interface CodeCancelActions {
  sendCode: (input: {
    jobId: string;
    requestKey: string;
  }) => Promise<SmsOptionResult<{ otpId: string | null }>>;
  cancelWithCode: (input: {
    jobId: string;
    otpId: string;
    code: string;
    categoryId: string;
    text: string | null;
  }) => Promise<SmsOptionResult<{ outcome: "cancelled" | "requested" }>>;
  /** The plain cancel: in this company it waits for a manager's approval. */
  askManager: (input: {
    jobId: string;
    categoryId: string;
    text: string | null;
  }) => Promise<{ ok: true } | { ok: false; errors: string[] }>;
}

/**
 * Cancel when the company asks for the customer's code (section 14, DL-1551): the same reason and
 * explanation as every cancel, then "Send code to customer", the code typed in, "Cancel with this
 * code". Without the code the cancellation waits for a manager ("Ask a manager instead").
 */
export function CodeCancelDialog({
  jobId,
  jobNumber,
  categories,
  actions,
  onClose,
  onDone,
}: {
  jobId: string;
  jobNumber: string;
  categories: CancelCategory[];
  actions: WithKey<CodeCancelActions>;
  onClose: () => void;
  onDone: (outcome: "cancelled" | "requested") => void;
}) {
  const active = categories.filter((c) => c.is_active);
  const [categoryId, setCategoryId] = useState(active[0]?.id ?? "");
  const [text, setText] = useState("");
  const [otpId, setOtpId] = useState<string | null>(null);
  const [code, setCode] = useState("");
  const [busy, setBusy] = useState(false);
  const [errors, setErrors] = useState<SmsOptionError[]>([]);
  const [other, setOther] = useState<string[]>([]);
  const sendKey = useRef<string | null>(null);
  const category = active.find((c) => c.id === categoryId);
  const textMissing = !!category?.is_text_required && !text.trim();
  const reasonReady = !!categoryId && !textMissing;
  const note = text.trim() || null;

  const send = async () => {
    sendKey.current ??= crypto.randomUUID();
    setBusy(true);
    setErrors([]);
    setOther([]);
    const r = await keyedAnswer(
      actions.sendCode,
      "CodeCancelDialog.sendCode",
    )({ jobId, requestKey: sendKey.current });
    sendKey.current = null;
    setBusy(false);
    if (r.ok && r.data.otpId) {
      setOtpId(r.data.otpId);
      setCode("");
    } else if (!r.ok) setErrors(isUnanswered(r) ? ["code_no_answer"] : r.errors);
  };
  const confirm = async () => {
    const typed = parseCode(code);
    if (!otpId || !typed) {
      setErrors(["code_invalid"]);
      return;
    }
    setBusy(true);
    setErrors([]);
    const r = await keyedAnswer(
      actions.cancelWithCode,
      "CodeCancelDialog.cancelWithCode",
    )({
      jobId,
      otpId,
      code: typed,
      categoryId,
      text: note,
    });
    setBusy(false);
    if (r.ok) onDone(r.data.outcome);
    else setErrors(r.errors);
  };
  const ask = async () => {
    setBusy(true);
    setErrors([]);
    setOther([]);
    const r = await keyedAnswer(
      actions.askManager,
      "CodeCancelDialog.askManager",
    )({ jobId, categoryId, text: note });
    setBusy(false);
    if (r.ok) onDone("requested");
    else setOther(r.errors);
  };

  return (
    <Dialog
      open
      title={t("smsOptions.cancel.title", { number: jobNumber })}
      description={t("smsOptions.cancel.codeIntro")}
      onClose={onClose}
      footer={
        <div className="smsopt-actions">
          <Button variant="ghost" onClick={onClose}>
            {t("jobs.cancel.keep")}
          </Button>
          <Button variant="secondary" disabled={busy || !reasonReady} onClick={() => void ask()}>
            {t("smsOptions.cancel.ask")}
          </Button>
          {otpId ? (
            <Button
              variant="danger"
              disabled={busy || !reasonReady || !parseCode(code)}
              onClick={() => void confirm()}
            >
              {t("smsOptions.cancel.confirm")}
            </Button>
          ) : (
            <Button variant="primary" disabled={busy || !reasonReady} onClick={() => void send()}>
              {t("smsOptions.cancel.sendCode")}
            </Button>
          )}
        </div>
      }
    >
      <div className="smsopt-stack">
        <Field label={t("jobs.cancel.category")} required>
          <Select
            value={categoryId}
            onChange={(e) => setCategoryId(e.target.value)}
            options={active.map((c) => ({ value: c.id, label: c.name }))}
          />
        </Field>
        <Field
          label={t("jobs.cancel.explanation")}
          required={!!category?.is_text_required}
          hint={
            category?.is_text_required
              ? t("jobs.cancel.explanationRequired")
              : t("jobs.cancel.explanationOptional")
          }
        >
          <textarea
            className="cust-textarea"
            rows={3}
            maxLength={300}
            value={text}
            onChange={(e) => setText(e.target.value)}
          />
        </Field>
        {otpId ? (
          <>
            <p className="smsopt-ok" role="status">
              {t("smsOptions.cancel.codeSent")}
            </p>
            <Field
              label={t("smsOptions.cancel.code")}
              hint={t("smsOptions.cancel.codeHint")}
              required
            >
              <Input
                className="smsopt-code"
                inputMode="numeric"
                autoComplete="one-time-code"
                maxLength={7}
                mono
                value={code}
                onChange={(e) => setCode(e.target.value)}
              />
            </Field>
            <span className="smsopt-inline">
              <Button size="sm" variant="ghost" disabled={busy} onClick={() => void send()}>
                {t("smsOptions.cancel.resend")}
              </Button>
            </span>
          </>
        ) : null}
        <p className="smsopt-muted">{t("smsOptions.cancel.askHint")}</p>
        <SmsOptionErrors errors={errors} />
        {other.length ? (
          <ul className="smsopt-errors" role="alert">
            {other.map((e) => (
              <li key={e}>{t(`jobs.errors.${e}`)}</li>
            ))}
          </ul>
        ) : null}
      </div>
    </Dialog>
  );
}
