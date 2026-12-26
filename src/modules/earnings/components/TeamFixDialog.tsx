"use client";
import { keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useState } from "react";
import { ActionButton, Button, Dialog, Input, RowToggle, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import type { EarningsResult, JobEarnings } from "../model";
import { EarningsErrors, useAction } from "./shared";

export type CorrectTeamAction = WithKey<
  (input: {
    jobId: string;
    assigned: string | null;
    accompanying: string[];
    lead: string | null;
    reason: string;
  }) => Promise<EarningsResult<{ job_id: string }>>
>;

/** Who really did a finished order, with a reason. The incentives follow (DL-6208). */
export function TeamFixDialog({
  jobId,
  fix,
  correct,
  onClose,
}: {
  jobId: string;
  fix: NonNullable<JobEarnings["team_fix"]>;
  correct: CorrectTeamAction;
  onClose: () => void;
}) {
  const [assigned, setAssigned] = useState(fix.assigned ?? "");
  const [others, setOthers] = useState<string[]>(fix.accompanying);
  const [lead, setLead] = useState(fix.lead ?? "");
  const [reason, setReason] = useState("");
  const { busy, errors, run } = useAction();
  const name = (p: { name: string; has_left: boolean }) =>
    p.has_left ? t("earnings.job.hasLeft", { name: p.name }) : p.name;
  const team = others.filter((x) => x !== assigned);
  // A workspace that takes no team any more still shows who went along, so they can be taken off.
  const companions = fix.people.filter(
    (p) => p.id !== assigned && (fix.is_team_allowed || fix.accompanying.includes(p.id)),
  );
  const chosen = fix.people.filter((p) => p.id === assigned || team.includes(p.id));
  const leadNow = chosen.some((p) => p.id === lead) ? lead : "";
  return (
    <Dialog
      open
      title={t("earnings.job.fixTeamTitle")}
      description={t("earnings.job.fixTeamHint")}
      onClose={onClose}
      footer={
        <div className="earn-actions">
          <Button variant="ghost" onClick={onClose}>
            {t("earnings.common.cancel")}
          </Button>
          <ActionButton
            busyLabel={t("core.feel.working")}
            variant="primary"
            disabled={busy || !reason.trim() || (!assigned && !fix.may_be_nobody)}
            doneLabel={false}
            onAction={async () => {
              const done = await run(() =>
                keyedAnswer(
                  correct,
                  "TeamFixDialog.correct",
                )({
                  jobId,
                  assigned: assigned || null,
                  accompanying: team,
                  lead: fix.is_lead_worker_used && leadNow ? leadNow : null,
                  reason,
                }),
              );
              if (done) onClose();
            }}
          >
            {t("earnings.job.saveTeam")}
          </ActionButton>
        </div>
      }
    >
      <Field label={t("earnings.job.assigned")}>
        <Select
          value={assigned}
          onChange={(e) => setAssigned(e.target.value)}
          options={[
            ...(fix.may_be_nobody || !fix.assigned
              ? [
                  {
                    value: "",
                    label: t(fix.may_be_nobody ? "earnings.job.nobody" : "earnings.job.choose"),
                  },
                ]
              : []),
            ...fix.people.map((p) => ({ value: p.id, label: name(p) })),
          ]}
        />
      </Field>
      {companions.length ? (
        <fieldset className="earn-team">
          <legend>{t("earnings.job.others")}</legend>
          {companions.map((p) => (
            <div key={p.id} className="earn-team__row">
              <RowToggle
                checked={others.includes(p.id)}
                rowLabel={name(p)}
                onChange={(on) =>
                  setOthers(on ? [...others, p.id] : others.filter((x) => x !== p.id))
                }
              />
              <span>{name(p)}</span>
            </div>
          ))}
        </fieldset>
      ) : null}
      {fix.is_lead_worker_used ? (
        <Field label={t("earnings.job.lead")}>
          <Select
            value={leadNow}
            onChange={(e) => setLead(e.target.value)}
            options={[
              { value: "", label: t("earnings.job.noLead") },
              ...chosen.map((p) => ({ value: p.id, label: name(p) })),
            ]}
          />
        </Field>
      ) : null}
      <Field label={t("earnings.common.reason")} required>
        <Input value={reason} maxLength={200} onChange={(e) => setReason(e.target.value)} />
      </Field>
      <EarningsErrors errors={errors} />
    </Dialog>
  );
}
