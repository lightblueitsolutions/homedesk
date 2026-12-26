"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { ActionButton, Button, Dialog, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { keyed, type WithKey } from "@/core/idempotency/keyed";
import {
  BRANCH_CODE_FORMATS,
  type AdminErrorKey,
  type AdminResult,
  type BranchCodeFormat,
} from "../../admin-model";
import { Errors } from "./Errors";
import { Field } from "./Field";
import "./admin.css";

/**
 * The branch ID format (standard 3.6). Super Admin only. The words for a branch and its head
 * moved to the Terminology screen (standard 6.1 §8.7, DL-3321). The format locks once a branch
 * exists: "Change format" renumbers every branch in one step after a confirmation.
 */
export function BranchWordsPanel({
  codeFormat,
  branchCount,
  changeFormat,
}: {
  codeFormat: BranchCodeFormat;
  branchCount: number;
  changeFormat: WithKey<
    (input: { format: BranchCodeFormat }) => Promise<AdminResult<{ changed: number }>>
  >;
}) {
  const router = useRouter();
  const [format, setFormat] = useState<BranchCodeFormat>(codeFormat);
  const [asking, setAsking] = useState(false);
  const [errors, setErrors] = useState<AdminErrorKey[]>([]);
  const [note, setNote] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  const submitFormat = async () => {
    setBusy(true);
    setErrors([]);
    setNote(null);
    const r = await keyed(changeFormat)({ format });
    setBusy(false);
    setAsking(false);
    if (!r.ok) {
      setErrors(r.errors);
      return;
    }
    setNote(t("access.admin.branchWords.changed", { count: r.data.changed }));
    router.refresh();
  };

  const formatLabel = (f: BranchCodeFormat) => t(`access.admin.branchWords.format.${f}`);

  return (
    <section className="adm-panel" aria-labelledby="branch-words-title">
      <h2 className="adm-panel__title" id="branch-words-title">
        {t("access.admin.branchWords.formatTitle")}
      </h2>
      <p className="adm-muted">
        {t("access.admin.branchWords.formatHint")}{" "}
        {branchCount > 0 ? t("access.admin.branchWords.formatLocked") : null}
      </p>
      <div className="adm-grid">
        <Field label={t("access.admin.branchWords.formatTitle")}>
          <Select
            value={format}
            onChange={(e) => setFormat(e.target.value as BranchCodeFormat)}
            options={BRANCH_CODE_FORMATS.map((f) => ({ value: f, label: formatLabel(f) }))}
          />
        </Field>
      </div>
      {format !== codeFormat ? (
        <div className="adm-buttons">
          <Button
            variant="secondary"
            type="button"
            disabled={busy}
            onClick={() => (branchCount > 0 ? setAsking(true) : void submitFormat())}
          >
            {t("access.admin.branchWords.change")}
          </Button>
        </div>
      ) : null}
      <Errors errors={errors} />
      {note ? (
        <p className="adm-note" role="status">
          {note}
        </p>
      ) : null}
      <Dialog
        open={asking}
        title={t("access.admin.branchWords.confirmTitle")}
        description={t("access.admin.branchWords.confirmBody", {
          count: branchCount,
          format: formatLabel(format),
        })}
        onClose={() => setAsking(false)}
        footer={
          <div className="adm-buttons">
            <Button variant="secondary" type="button" onClick={() => setAsking(false)}>
              {t("access.admin.cancel")}
            </Button>
            <ActionButton
              doneLabel={false}
              variant="primary"
              type="button"
              disabled={busy}
              onAction={() => submitFormat()}
            >
              {t("access.admin.branchWords.confirm")}
            </ActionButton>
          </div>
        }
      />
    </section>
  );
}
