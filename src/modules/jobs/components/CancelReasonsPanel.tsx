"use client";
import { keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useRouter } from "next/navigation";
import { useState } from "react";
import { ActionButton, Input, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import type { CancelCategory, JobsErrorKey, JobsResult } from "../model";
import { ErrorList } from "./ErrorList";

type Save = (input: {
  id: string | null;
  name: string;
  isTextRequired: boolean;
  isActive: boolean;
}) => Promise<JobsResult<string>>;

/**
 * The company's cancel reasons (DL-322): the Owner adds, renames and switches them on or off.
 * Reasons are never deleted, so old cancellations keep their reason.
 */
export function CancelReasonsPanel({
  categories,
  canEdit,
  save,
}: {
  categories: CancelCategory[];
  canEdit: boolean;
  save: WithKey<Save>;
}) {
  return (
    <section className="jobs-panel" aria-labelledby="cancel-reasons-title">
      <h2 id="cancel-reasons-title" className="jobs-panel__title">
        {t("jobs.settings.cancelTitle")}
      </h2>
      <p className="jobs-muted">{t("jobs.settings.cancelHelp")}</p>
      <ul className="jobs-reasons">
        {categories.map((c) => (
          <ReasonRow
            key={`${c.id}:${c.name}:${c.is_active}:${c.is_text_required}`}
            c={c}
            canEdit={canEdit}
            save={save}
          />
        ))}
        {canEdit ? <ReasonRow c={null} canEdit save={save} /> : null}
      </ul>
    </section>
  );
}

function ReasonRow({
  c,
  canEdit,
  save,
}: {
  c: CancelCategory | null;
  canEdit: boolean;
  save: WithKey<Save>;
}) {
  const router = useRouter();
  const [name, setName] = useState(c?.name ?? "");
  const [textRequired, setTextRequired] = useState(c?.is_text_required ?? false);
  const [active, setActive] = useState(c?.is_active ?? true);
  const [busy, setBusy] = useState(false);
  const [errors, setErrors] = useState<JobsErrorKey[]>([]);
  const changed =
    !c || name.trim() !== c.name || textRequired !== c.is_text_required || active !== c.is_active;
  const submit = async () => {
    setBusy(true);
    setErrors([]);
    const r = await keyedAnswer(
      save,
      "ReasonRow.save",
    )({
      id: c?.id ?? null,
      name: name.trim(),
      isTextRequired: textRequired,
      isActive: active,
    });
    setBusy(false);
    if (!r.ok) {
      setErrors(r.errors);
      return;
    }
    if (!c) {
      setName("");
      setTextRequired(false);
      setActive(true);
    }
    router.refresh();
  };
  return (
    <li className="jobs-reason" data-new={c ? undefined : "true"}>
      <Field label={c ? t("jobs.settings.cancelName") : t("jobs.settings.cancelNew")}>
        <Input
          value={name}
          maxLength={60}
          disabled={!canEdit}
          onChange={(e) => setName(e.target.value)}
        />
      </Field>
      <div className="jobs-reason__toggles">
        <Toggle
          checked={textRequired}
          disabled={!canEdit}
          onChange={setTextRequired}
          label={t("jobs.settings.cancelTextRequired")}
        />
        {c ? (
          <Toggle
            checked={active}
            disabled={!canEdit}
            onChange={setActive}
            label={t("jobs.settings.cancelActive")}
          />
        ) : null}
      </div>
      {canEdit ? (
        <ActionButton
          doneLabel={false}
          variant={c ? "secondary" : "primary"}
          disabled={busy || !changed || !name.trim()}
          onAction={() => submit()}
        >
          {c ? t("jobs.settings.cancelSave") : t("jobs.settings.cancelAdd")}
        </ActionButton>
      ) : null}
      <ErrorList errors={errors} />
    </li>
  );
}
