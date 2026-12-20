"use client";

import type { ReactNode } from "react";
import { t } from "@/core/i18n";
import { ActionButton } from "./action-button";
import "./section-save.css";

/**
 * The Save of one Settings section, placed inside that section (Ibrahim, 13 Dec 2026: one Save at
 * the foot of a long page was missed, and a refused save showed its message far from the button).
 * The button itself reads "Saving…" then "Saved" (with the green tick at the top right of the
 * section, ActionButton), and beside it "Not saved yet" while the section has unsaved changes.
 * A refusal shows above it (the text comes from the screen as `errors`).
 */
export function SectionSave({
  label,
  onSave,
  busy,
  saved,
  dirty,
  errors,
  disabled,
  submit,
}: {
  /** The button's words, naming the section, such as "Save support contact". */
  label: string;
  /** Leave out when the button submits its own form (`submit`). */
  onSave?: () => void;
  busy: boolean;
  saved: boolean;
  dirty: boolean;
  /** Refusals for this section, already in plain words. */
  errors?: ReactNode;
  disabled?: boolean;
  /** The button submits the section's form, so Enter in a box saves the section too. */
  submit?: boolean;
}) {
  return (
    <div className="section-save">
      {errors}
      <div className="section-save__row">
        {/* Shows "Saving…" with a spinner at once and cannot be pressed twice (8.1 section 25.4). */}
        <ActionButton
          variant="primary"
          type={submit ? "submit" : "button"}
          busy={busy}
          busyLabel={t("shell.sectionSave.saving")}
          done={saved && !dirty}
          disabled={disabled}
          onAction={submit ? undefined : onSave}
        >
          {label}
        </ActionButton>
        {dirty ? <p className="section-save__unsaved">{t("shell.sectionSave.unsaved")}</p> : null}
      </div>
    </div>
  );
}
