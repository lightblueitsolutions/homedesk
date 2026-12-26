"use client";

import { useState } from "react";
import { ActionButton, Badge, Button, Dialog, Input, type Tone } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import type { PlanStatus, RecurringErrorKey, RecurringResult } from "../model";
import "@/modules/complaints/ui/complaints.css";
import "./recurring.css";

const TONE: Readonly<Record<PlanStatus, Tone>> = {
  awaiting_confirmation: "warn",
  active: "brand",
  paused: "danger",
  expired: "neutral",
  cancelled: "neutral",
  declined: "neutral",
};

export function StatusBadge({ status }: { status: PlanStatus }) {
  return <Badge tone={TONE[status]}>{t(`recurring.status.${status}`)}</Badge>;
}

/** The refusals of an action, in plain words from the language file. */
export function RecurringErrors({ errors }: { errors: readonly RecurringErrorKey[] }) {
  if (!errors.length) return null;
  return (
    <div className="cmp-error" role="alert">
      {[...new Set(errors)].map((e) => (
        <p key={e}>{t(`recurring.errors.${e}`)}</p>
      ))}
    </div>
  );
}

/** One question with a reason (and a new date when a date is moved); each opening starts empty. */
export function ReasonAsk({
  title,
  text,
  confirmLabel,
  danger,
  date,
  onClose,
  onConfirm,
}: {
  title: string;
  text: string;
  confirmLabel: string;
  danger?: boolean;
  /** Asks for a new date too, from this day on. */
  date?: { min: string };
  onClose: () => void;
  onConfirm: (reason: string, date: string) => Promise<RecurringResult<unknown>>;
}) {
  const [reason, setReason] = useState("");
  const [day, setDay] = useState("");
  const [errors, setErrors] = useState<RecurringErrorKey[]>([]);
  return (
    <Dialog
      open
      onClose={onClose}
      title={title}
      description={text}
      footer={
        <div className="cmp-actions">
          <Button variant="ghost" onClick={onClose}>
            {t("recurring.common.cancel")}
          </Button>
          <ActionButton
            variant={danger ? "danger" : "primary"}
            disabled={reason.trim().length < 3 || (date && !day)}
            doneLabel={false}
            onAction={async () => {
              setErrors([]);
              const r = await onConfirm(reason.trim(), day);
              if (r.ok) onClose();
              else setErrors(r.errors);
            }}
          >
            {confirmLabel}
          </ActionButton>
        </div>
      }
    >
      <div className="rec-stack">
        {date ? (
          <Field label={t("recurring.dialog.newDate")} required>
            <Input
              type="date"
              value={day}
              min={date.min}
              onChange={(e) => setDay(e.target.value)}
            />
          </Field>
        ) : null}
        <Field
          label={t("recurring.fields.reason")}
          hint={t("recurring.dialog.reasonHint")}
          required
        >
          <textarea
            className="cmp-textarea rec-reason"
            rows={3}
            maxLength={300}
            value={reason}
            onChange={(e) => setReason(e.target.value)}
          />
        </Field>
        <RecurringErrors errors={errors} />
      </div>
    </Dialog>
  );
}
