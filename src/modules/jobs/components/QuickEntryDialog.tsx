"use client";
import { useEffect, useRef, useState } from "react";
import { keyedAnswer, type WithKey } from "@/core/idempotency/keyed";
import { ActionButton, Button, Dialog, Input, Select, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { PhoneInput } from "@/core/phone/PhoneInput";
import { Field } from "@/modules/customers/components/Field";
import type { DuplicateJob, JobsErrorKey } from "../model";
import { DuplicateWarning } from "./DuplicateWarning";
import { ErrorList } from "./ErrorList";

/** The save behind a Quick Entry button (createQuickEntry on the server). */
export type QuickEntrySubmit = WithKey<
  (input: {
    buttonId: string;
    branchId: string;
    mobile: string | null;
    isNumberPending: boolean;
    customerName: string | null;
    duplicateReason?: string | null;
  }) => Promise<
    | { ok: true; data: { jobs: Array<{ id: string; job_number: string }> } }
    | { ok: false; errors: JobsErrorKey[]; duplicates?: DuplicateJob[] }
  >
>;

/**
 * Type the mobile number and add the job. With `branches` (two or more) the person first chooses
 * the branch; the database checks the button is switched on there (create_quick_entry).
 */
export function QuickEntryDialog({
  button,
  branchId,
  branches,
  onClose,
  onDone,
  submit,
  countryCode,
}: {
  countryCode: string;
  button: { id: string; label: string };
  branchId?: string;
  branches?: Array<{ id: string; name: string }>;
  onClose: () => void;
  onDone: (jobNumber: string) => void;
  submit: QuickEntrySubmit;
}) {
  const [branch, setBranch] = useState(branchId ?? "");
  const [mobile, setMobile] = useState("");
  const [numberPending, setNumberPending] = useState(false);
  const [name, setName] = useState("");
  const [busy, setBusy] = useState(false);
  const [errors, setErrors] = useState<JobsErrorKey[]>([]);
  // The warning is about this number, in this branch: with another one it is asked again (DL-5952).
  const asked = `${branch}|${numberPending ? "" : mobile}`;
  const [warning, setWarning] = useState<{ asked: string; list: DuplicateJob[] } | null>(null);
  const duplicates = warning?.asked === asked ? warning.list : null;
  // What the form says now: an answer that comes back after a change is about something else.
  const current = useRef(asked);
  useEffect(() => {
    current.current = asked;
  }, [asked]);
  const chooseBranch = !branchId && (branches?.length ?? 0) > 1;
  const send = async (duplicateReason: string | null = null) => {
    if (!branch) {
      setErrors(["branch_invalid"]);
      return;
    }
    setBusy(true);
    setErrors([]);
    const r = await keyedAnswer(
      submit,
      "QuickEntryDialog.submit",
    )({
      buttonId: button.id,
      branchId: branch,
      mobile: numberPending ? null : mobile.replace(/[^\d+]/g, ""),
      isNumberPending: numberPending,
      customerName: name.trim() || null,
      duplicateReason,
    });
    setBusy(false);
    if (r.ok) onDone(r.data.jobs[0]?.job_number ?? "");
    else if (r.duplicates && current.current !== asked) setErrors(["entry_changed"]);
    else if (r.duplicates) setWarning({ asked, list: r.duplicates });
    else setErrors(r.errors);
  };
  return (
    <Dialog
      open
      title={button.label}
      description={t("jobs.quick.description")}
      onClose={onClose}
      footer={
        <div className="jobs-actions">
          <Button variant="ghost" onClick={onClose}>
            {t("jobs.common.close")}
          </Button>
          <ActionButton
            variant="primary"
            disabled={duplicates !== null}
            busy={busy}
            onAction={() => send()}
            doneLabel={false}
          >
            {t("jobs.quick.save")}
          </ActionButton>
        </div>
      }
    >
      <div className="app-stack">
        {chooseBranch ? (
          <Field label={t("jobs.entry.branch")} required>
            <Select
              aria-label={t("jobs.entry.branch")}
              value={branch}
              onChange={(e) => setBranch(e.target.value)}
              options={[
                { value: "", label: t("jobs.quick.chooseBranch") },
                ...(branches ?? []).map((b) => ({ value: b.id, label: b.name })),
              ]}
            />
          </Field>
        ) : null}
        <Toggle
          checked={numberPending}
          onChange={setNumberPending}
          label={t("jobs.entry.numberPending")}
          hint={t("jobs.entry.numberPendingHint")}
        />
        {numberPending ? null : (
          <Field label={t("jobs.entry.mobile")} required>
            <PhoneInput
              autoFocus={!chooseBranch}
              value={mobile}
              defaultCode={countryCode}
              onChange={setMobile}
            />
          </Field>
        )}
        <Field label={t("jobs.entry.customerName")} hint={t("jobs.quick.nameHint")}>
          <Input value={name} maxLength={120} onChange={(e) => setName(e.target.value)} />
        </Field>
        <ErrorList errors={errors} />
        {duplicates ? (
          <DuplicateWarning
            duplicates={duplicates}
            busy={busy}
            onBack={() => setWarning(null)}
            onContinue={(reason) => void send(reason)}
          />
        ) : null}
      </div>
    </Dialog>
  );
}
