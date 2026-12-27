"use client";

import { useState } from "react";
import { ActionButton, Button, Dialog, Input, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import type { JobsErrorKey } from "../model";
import { ErrorList } from "./ErrorList";

export function ReasonDialog({
  title,
  busy,
  errors,
  onClose,
  onSave,
}: {
  title: string;
  busy: boolean;
  errors: JobsErrorKey[];
  onClose: () => void;
  onSave: (reason: string) => Promise<unknown> | void;
}) {
  const [text, setText] = useState("");
  return (
    <Dialog
      open
      title={title}
      onClose={onClose}
      footer={
        <div className="jobs-actions">
          <Button variant="ghost" onClick={onClose}>
            {t("jobs.common.close")}
          </Button>
          <ActionButton
            variant="primary"
            disabled={busy || !text.trim()}
            onAction={() => onSave(text.trim())}
          >
            {t("jobs.common.save")}
          </ActionButton>
        </div>
      }
    >
      <div className="app-stack">
        <Field label={t("jobs.sheet.reason")} required>
          <Input value={text} maxLength={300} onChange={(e) => setText(e.target.value)} />
        </Field>
        <ErrorList errors={errors} />
      </div>
    </Dialog>
  );
}

export function RejectDialog({
  busy,
  errors,
  onClose,
  onSave,
}: {
  busy: boolean;
  errors: JobsErrorKey[];
  onClose: () => void;
  onSave: (note: string | null, outcome: "cancel" | "back_to_new") => Promise<unknown> | void;
}) {
  const [note, setNote] = useState("");
  const [outcome, setOutcome] = useState<"cancel" | "back_to_new">("back_to_new");
  return (
    <Dialog
      open
      title={t("jobs.sheet.rejectTitle")}
      onClose={onClose}
      footer={
        <div className="jobs-actions">
          <Button variant="ghost" onClick={onClose}>
            {t("jobs.common.close")}
          </Button>
          <ActionButton
            variant="danger"
            disabled={busy}
            onAction={() => onSave(note.trim() || null, outcome)}
          >
            {t("jobs.sheet.reject")}
          </ActionButton>
        </div>
      }
    >
      <div className="app-stack">
        <Field label={t("jobs.sheet.rejectOutcome")}>
          <Select
            value={outcome}
            onChange={(e) => setOutcome(e.target.value as "cancel" | "back_to_new")}
            options={[
              { value: "back_to_new", label: t("jobs.sheet.rejectBack") },
              { value: "cancel", label: t("jobs.sheet.rejectCancel") },
            ]}
          />
        </Field>
        <Field label={t("jobs.sheet.note")}>
          <Input value={note} maxLength={500} onChange={(e) => setNote(e.target.value)} />
        </Field>
        <ErrorList errors={errors} />
      </div>
    </Dialog>
  );
}

export function DecideCancelDialog({
  isOwn,
  busy,
  errors,
  onClose,
  onDecide,
}: {
  /** They asked for it themselves: they can keep the order, and someone else approves (DL-5922). */
  isOwn: boolean;
  busy: boolean;
  errors: JobsErrorKey[];
  onClose: () => void;
  onDecide: (approve: boolean, note: string | null) => Promise<unknown> | void;
}) {
  const [note, setNote] = useState("");
  return (
    <Dialog
      open
      title={t("jobs.sheet.decideTitle")}
      onClose={onClose}
      footer={
        <div className="jobs-actions">
          <ActionButton
            variant="ghost"
            disabled={busy}
            onAction={() => onDecide(false, note.trim() || null)}
          >
            {t("jobs.sheet.keepJob")}
          </ActionButton>
          {isOwn ? null : (
            <ActionButton
              variant="danger"
              disabled={busy}
              onAction={() => onDecide(true, note.trim() || null)}
            >
              {t("jobs.sheet.approveCancel")}
            </ActionButton>
          )}
        </div>
      }
    >
      <div className="app-stack">
        {isOwn ? <p>{t("jobs.errors.own_request")}</p> : null}
        <Field label={t("jobs.sheet.note")}>
          <Input value={note} maxLength={300} onChange={(e) => setNote(e.target.value)} />
        </Field>
        <ErrorList errors={errors} />
      </div>
    </Dialog>
  );
}
