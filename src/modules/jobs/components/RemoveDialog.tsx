"use client";

import { useState } from "react";
import { ActionButton, Button, Dialog, Input } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import type { JobsErrorKey } from "../model";
import { ErrorList } from "./ErrorList";

/** Asks why something is taken off an order. It goes to the recycle bin, with the reason. */
export function RemoveDialog({
  title,
  label,
  hint,
  busy,
  errors,
  onClose,
  onRemove,
}: {
  title: string;
  label: string;
  hint: string;
  busy: boolean;
  errors: JobsErrorKey[];
  onClose: () => void;
  onRemove: (reason: string) => Promise<unknown> | void;
}) {
  const [reason, setReason] = useState("");
  return (
    <Dialog
      open
      title={title}
      onClose={onClose}
      footer={
        <>
          <Button variant="secondary" onClick={onClose}>
            {t("jobs.common.cancel")}
          </Button>
          <ActionButton
            variant="danger"
            disabled={!reason.trim()}
            busy={busy}
            doneLabel={false}
            onAction={() => onRemove(reason.trim())}
          >
            {t("jobs.uploads.remove")}
          </ActionButton>
        </>
      }
    >
      <div className="jobs-upload">
        <Field label={label} hint={hint}>
          <Input value={reason} maxLength={300} onChange={(e) => setReason(e.target.value)} />
        </Field>
        <ErrorList errors={errors} />
      </div>
    </Dialog>
  );
}
