"use client";

import { useState } from "react";
import { ActionButton, Button, Dialog } from "@/core/ui";
import { Field } from "./Field";
import { useLabelled } from "./CustomersProvider";

/** Every destructive action asks for confirmation and a reason (Playbook 12.3 item 6). */
type ReasonDialogProps = {
  open: boolean;
  title: string;
  description?: string;
  confirmLabel: string;
  onClose: () => void;
  onConfirm: (reason: string) => Promise<void>;
};

export function ReasonDialog(props: ReasonDialogProps) {
  // Mounted only while open, so every opening starts empty.
  return props.open ? <ReasonDialogBody {...props} /> : null;
}

function ReasonDialogBody({
  open,
  title,
  description,
  confirmLabel,
  onClose,
  onConfirm,
}: ReasonDialogProps) {
  const t = useLabelled();
  const [reason, setReason] = useState("");
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const ok = reason.trim().length >= 3;
  return (
    <Dialog
      open={open}
      onClose={onClose}
      title={title}
      description={description}
      footer={
        <div className="cust-actions">
          <Button variant="ghost" onClick={onClose}>
            {t("customers.common.cancel")}
          </Button>
          <ActionButton
            busy={busy}
            doneLabel={false}
            variant="danger"
            disabled={!ok}
            onAction={async () => {
              setBusy(true);
              try {
                await onConfirm(reason.trim());
                onClose();
              } catch (e) {
                setError(e instanceof Error ? e.message : String(e));
              } finally {
                setBusy(false);
              }
            }}
          >
            {confirmLabel}
          </ActionButton>
        </div>
      }
    >
      <Field label={t("customers.common.reason")} required hint={t("customers.common.reasonHint")}>
        <textarea
          className="cust-textarea"
          value={reason}
          maxLength={300}
          rows={3}
          onChange={(e) => setReason(e.target.value)}
          aria-label={t("customers.common.reason")}
        />
      </Field>
      {error ? (
        <p className="cust-error" role="alert">
          {error}
        </p>
      ) : null}
    </Dialog>
  );
}
