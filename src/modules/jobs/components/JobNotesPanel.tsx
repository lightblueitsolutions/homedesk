"use client";
import { answered, keyedAnswer, type WithKey } from "@/core/idempotency/keyed";

import { useState } from "react";
import { ActionButton, Button, useRefreshAndWait } from "@/core/ui";
import { t } from "@/core/i18n";
import { useFormats } from "@/core/regional/RegionalProvider";
import { Field } from "@/modules/customers/components/Field";
import type { JobNote } from "../extras";
import type { JobsErrorKey, JobsResult } from "../model";
import { ErrorList } from "./ErrorList";
import { RemoveDialog } from "./RemoveDialog";

export interface JobNoteActions {
  add: WithKey<(input: { jobId: string; body: string }) => Promise<JobsResult<unknown>>>;
  remove: WithKey<(input: { noteId: string; reason: string }) => Promise<JobsResult<unknown>>>;
}

/**
 * Internal staff notes on one order (Phase 1 section 7.4, DL-5901), newest first. The same panel is
 * on the order page and on the field person's phone. Never shown to the customer.
 */
export function JobNotesPanel({
  jobId,
  notes,
  actions,
  variant = "desk",
}: {
  jobId: string;
  notes: JobNote[];
  actions: JobNoteActions;
  variant?: "desk" | "phone";
}) {
  const formats = useFormats();
  const [, refreshAndWait] = useRefreshAndWait();
  const [text, setText] = useState("");
  const [busy, setBusy] = useState(false);
  const [removing, setRemoving] = useState<string | null>(null);
  const [errors, setErrors] = useState<JobsErrorKey[]>([]);
  const phone = variant === "phone";

  const run = async (fn: () => Promise<JobsResult<unknown>>) => {
    setBusy(true);
    setErrors([]);
    const r = await answered(fn);
    if (r.ok) await refreshAndWait();
    else setErrors(r.errors);
    setBusy(false);
    return r.ok;
  };

  const titleId = `job-notes-${jobId}`;
  return (
    <section
      className={phone ? "field-section jobs-notes" : "jobs-panel jobs-notes"}
      aria-labelledby={titleId}
      data-testid="job-notes"
    >
      <h2 id={titleId} className={phone ? "field-section__title" : "jobs-panel__title"}>
        {t("jobs.notes.title")}
      </h2>
      <p className="jobs-muted">{t("jobs.notes.help")}</p>
      {notes.length ? (
        <ul className="jobs-notes__list">
          {notes.map((n) => (
            <li key={n.id}>
              <p className="jobs-needs">{n.body}</p>
              <span className="jobs-notes__foot">
                <span className="jobs-muted">
                  {n.by ?? t("jobs.notes.someone")} · {formats.dateTime(n.at)}
                </span>
                {n.can_remove ? (
                  <Button
                    size="sm"
                    variant="ghost"
                    disabled={busy}
                    onClick={() => {
                      setErrors([]);
                      setRemoving(n.id);
                    }}
                  >
                    {t("jobs.notes.remove")}
                  </Button>
                ) : null}
              </span>
            </li>
          ))}
        </ul>
      ) : (
        <p className="jobs-muted">{t("jobs.notes.none")}</p>
      )}
      <Field label={t("jobs.notes.label")}>
        <textarea
          className={phone ? "field-textarea" : "cust-textarea"}
          value={text}
          rows={2}
          maxLength={1000}
          placeholder={t("jobs.notes.placeholder")}
          onChange={(e) => setText(e.target.value)}
        />
      </Field>
      <div className="jobs-actions">
        <ActionButton
          variant="secondary"
          disabled={!text.trim()}
          busy={busy && !removing}
          busyLabel={t("jobs.notes.adding")}
          doneLabel={false}
          onAction={() =>
            run(() =>
              keyedAnswer(actions.add, "JobNotesPanel.add")({ jobId, body: text.trim() }),
            ).then(
              // What was typed while this one was saving stays.
              (ok) => ok && setText((now) => (now === text ? "" : now)),
            )
          }
        >
          {t("jobs.notes.add")}
        </ActionButton>
      </div>
      {!removing ? <ErrorList errors={errors} /> : null}
      {removing ? (
        <RemoveDialog
          title={t("jobs.notes.removeTitle")}
          label={t("jobs.notes.removeReason")}
          hint={t("jobs.notes.removeHint")}
          busy={busy}
          errors={errors}
          onClose={() => setRemoving(null)}
          onRemove={(reason) =>
            run(() =>
              keyedAnswer(actions.remove, "JobNotesPanel.remove")({ noteId: removing, reason }),
            ).then((ok) => ok && setRemoving(null))
          }
        />
      ) : null}
    </section>
  );
}
